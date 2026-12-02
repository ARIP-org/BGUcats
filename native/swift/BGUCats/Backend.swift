import Foundation

/// The member API (`/api/v1`, docs/app-plan/04-api.md), as far as this app
/// uses it yet.
protocol Backend {
    /// The caller's account. The app asks this first, always.
    func me() async throws -> Me
    func feed(cursor: String?) async throws -> FeedPage
    /// Likes or unlikes; answers with the post's new count.
    func like(postId: String, on: Bool) async throws -> Int
    /// Accepts the terms of this version (`Me.termsCurrent`); answers with
    /// the account as it is now.
    func acceptTerms(version: String) async throws -> Me

    // The capture flow (docs/app-plan/04-api.md, "The capture flow", rows
    // 1 to 4), on the desk's API as the web app's upload queue calls it.
    // Every call is safe to repeat: the ids are made on the phone.

    // Each answers the HTTP status it got, for the trail.

    /// `POST /api/encounters`: the encounter, with its place if it has one.
    func createEncounter(id: String, place: Fix?) async throws -> Int
    /// `POST /api/encounters/{id}/media`: the photo's record as `pending`,
    /// and where to upload its bytes.
    func startPhoto(_ photo: PhotoStart) async throws -> Started
    /// The bytes, to the presigned POST. `progress` hears 0 to 1.
    func upload(_ file: URL, to target: Presigned, progress: @escaping @Sendable (Double) -> Void) async throws -> Stored
    /// `POST /api/photos/{id}/complete`: the server confirms the file.
    func complete(photoId: String) async throws -> Int

    // What follows the photos (rows 6, 8 and 9), once every photo of the
    // encounter is confirmed.

    /// `POST /api/encounters/{id}/pick`: which cat the member said it was.
    func pick(encounterId: String, _ pick: PickBody) async throws -> Int
    /// `POST /api/v1/proposals`: "A cat that isn't here". Sent again with
    /// the same `proposalId`, it is the same proposal.
    func propose(_ proposal: ProposalBody) async throws -> Int
    /// `POST /api/v1/posts`: the post. Sent again with the same `postId`,
    /// it is the same post.
    func post(_ post: PostBody) async throws -> Int

    /// `GET /api/v1/cats`: every public cat, for "Which cat?".
    func cats() async throws -> [Cat]
    /// `GET /api/v1/cats` whole: the cats and today's cat of the day, for
    /// the gallery.
    func catList() async throws -> CatList
    /// `GET /api/v1/cats/{catId}`: a cat's page.
    func cat(id: String) async throws -> CatDetail
    /// `GET /api/v1/cats/{catId}/posts`: the cat's visible posts, newest
    /// first, as the feed's cards.
    func catPosts(id: String, cursor: String?) async throws -> FeedPage
    /// `GET /api/v1/me/cats`: every cat the member met, by its id, with how
    /// often and since when: the collection. Names and covers are
    /// `catList`'s; a cat that is gone the server leaves out.
    func meCats() async throws -> [String: Met]

    // The name poll on a cat's page (docs/app-plan/04-api.md). Each answers
    // with the poll as it is now, the same as `names` would.

    /// `GET /api/v1/cats/{catId}/names`.
    func names(catId: String) async throws -> Poll
    /// `POST /api/v1/cats/{catId}/names` `{name}`: a name for the poll, with
    /// the caller's vote. One that is already an option is a vote for it.
    func suggest(catId: String, name: String) async throws -> Poll
    /// `PUT /api/v1/cats/{catId}/vote` `{nameKey}`: the caller's one vote,
    /// moved to this option.
    func vote(catId: String, nameKey: String) async throws -> Poll
    /// `DELETE /api/v1/cats/{catId}/vote`: taken back.
    func unvote(catId: String) async throws -> Poll

    /// `POST /api/v1/cats/{catId}/feedings` `{feedingId, spotId?}`: the
    /// member fed this cat, now. Answers the cat's new `lastFedAt`. Needs
    /// the terms; `too_soon` (one per cat every four hours) and
    /// `rate_limited` (six a day) refuse it. The same `feedingId` again
    /// answers as the first time.
    func logFeeding(catId: String, _ feeding: FeedingBody) async throws -> Date?

    // The member's own account (docs/app-plan/04-api.md, "Me").

    /// `PATCH /me` `{displayName}`: the account as it is now, the new name
    /// `namePending` until it has been checked. Needs the terms.
    func rename(_ displayName: String) async throws -> Me
    /// `PUT /me/username` `{username}`: the account as it is now. Needs the
    /// terms; `bad_username` and `name_taken` refuse it.
    func chooseUsername(_ username: String) async throws -> Me
    /// `PATCH /me` `{caseAlerts}`: the volunteers' switch, "Tell me about
    /// cats that need help" (CA13). The account as it is now; needs no
    /// terms.
    func setCaseAlerts(_ on: Bool) async throws -> Me
    /// `GET /me/posts`: the member's posts, those others cannot see
    /// included, each with its state. One page: the server sends them all.
    func myPosts() async throws -> FeedPage
    /// `DELETE /me` `{"confirm": confirm}`, which the server takes only as
    /// "delete". True when it answered `{"deleting": true}`.
    func deleteAccount(confirm: String) async throws -> Bool

    // The profile photo (docs/app-plan/04-api.md, the three avatar rows):
    // where to send it, the bytes, the confirmation; and removing it.

    /// `POST /me/avatar`: an avatar id, and a presigned upload pinned to
    /// the member's own key, to JPEG and to 200 KB. Needs the terms; five
    /// a day (`rate_limited`).
    func startAvatar() async throws -> AvatarStart
    /// The JPEG (`Avatar.ready`) to that upload. Answers storage's status.
    func uploadAvatar(_ jpeg: Data, to target: Presigned) async throws -> Int
    /// `POST /me/avatar/{avatarId}/complete`: the account as it is now,
    /// the new photo `avatarPending` until it has been checked.
    /// `bad_photo`: not a JPEG, or one that still carries EXIF, XMP or IPTC.
    func completeAvatar(avatarId: String) async throws -> Me
    /// `DELETE /me/avatar`: the account with no photo.
    func removeAvatar() async throws -> Me

    // Friends and a person's page (docs/app-plan/04-api.md, "Friends").
    // Neither removing a friend nor blocking needs the terms.

    /// `GET /friends?period=…`: the member and their friends, most cats
    /// found in the period first.
    func friends(period: FriendsPeriod) async throws -> [Friend]
    /// `GET /users/{userId}`: `gone` for nobody, an account that is going,
    /// and anyone a block keeps apart from the member.
    func person(userId: String) async throws -> PersonDetail
    /// `GET /users/{userId}/posts`: their visible posts, newest first, as
    /// the feed's cards.
    func personPosts(userId: String, cursor: String?) async throws -> FeedPage
    /// `DELETE /friends/{userId}`: both sides. The same answer if they were
    /// not friends.
    func removeFriend(userId: String) async throws
    /// `PUT /blocks/{userId}`: the block, and the end of the friendship.
    /// Twice is once.
    func block(userId: String) async throws
    /// `GET /blocks`: the people the member blocked, newest first (never
    /// who blocked the member).
    func blocks() async throws -> [Person]
    /// `DELETE /blocks/{userId}`: the block goes. They are not friends
    /// again: that takes a new invite.
    func unblock(userId: String) async throws
    /// `POST /invites/{code}/accept`: the member and the code's owner are
    /// friends; the owner as a person. The same answer when they were
    /// already. `gone` for a code nobody has (or a block between them),
    /// `own_invite` (409) for the member's own, `rate_limited` past 30 a
    /// day. Needs the terms.
    func acceptInvite(code: String) async throws -> Person

    /// `GET /achievements`: the member's points, level, counters, badges
    /// and the rules. Read each time the page opens, and by Profile's row.
    func achievements() async throws -> Achievements

    /// `GET /me/proposals`: the new cats the member proposed, newest first,
    /// each with what became of it. Read each time My proposals opens.
    func myProposals() async throws -> [Proposal]

    // Cases (docs/app-plan/04-api.md, "Cases"): every route answers 404
    // while the account's `cases` flag is off (`GET /me`'s `cases.open`).

    /// `GET /cases/info`: whether a case can be opened now, and the number
    /// to call with who answers it.
    func caseInfo() async throws -> CaseInfo
    /// `POST /cases`: the case. Sent again with the same `caseId`, it is
    /// the same case. Needs the terms; `uploading` (425) while a photo's
    /// record is not written yet, `not_ready` (409) while no number is
    /// set, `rate_limited` (429) past three a day. Answers the status.
    func openCase(_ body: CaseBody) async throws -> Int
    /// `GET /cases/mine`: the member's cases, newest first.
    func myCases() async throws -> [CatCase]
    /// `GET /cases/{caseId}`: any case, to every member; `gone` (404) once
    /// its reporter deleted it.
    func catCase(id: String) async throws -> CatCase
    /// `GET /cases`: every open case, most urgent first, the oldest first
    /// within each (since H6, to every member).
    func openCases() async throws -> [CatCase]
    /// `PUT /cases/{caseId}/going`, or `DELETE` to take it back: "I'm
    /// going". The case as it is now. The reporter's is `own_case` (409);
    /// a closed case `closed` (409) with the case in `ApiError.current`.
    /// Needs the terms.
    func going(caseId: String, on: Bool) async throws -> CatCase
    /// `PUT /cases/{caseId}/ok`, or `DELETE`: "The cat is OK". The second
    /// different person's closes the case. As `going` otherwise.
    func catIsOK(caseId: String, on: Bool) async throws -> CatCase
    /// `PUT /cases/{caseId}/status` `{status: "closed", outcome}`: an
    /// admin's close. `closed` (409) carries the case as the server has it
    /// in `ApiError.current`. Needs the terms.
    func closeCase(id: String, outcome: String) async throws -> CatCase
    /// `DELETE /cases/{caseId}`: its reporter's alone. The same call again
    /// answers the same.
    func deleteCase(id: String) async throws
    /// `POST /cases/{caseId}/messages` `{messageId, text}`: the message as
    /// stored. The same `messageId` again is the same message. Needs the
    /// terms; `closed` (409) and `rate_limited` refuse it.
    func sendCaseMessage(caseId: String, messageId: String, text: String) async throws -> CatCase.Message

    // Recognition (CLAUDE.md, "Shared vectors"), on the desk's API.

    /// `GET /api/recognition/vectors?version=…&after=…`: the labeled
    /// photos' vectors for one model, a page at a time. Any member.
    func vectors(version: String, after: String?) async throws -> VectorPage
    /// `GET /api/recognition/gallery`: every labeled photo, with its 1024
    /// px derivative. Admins.
    func gallery() async throws -> [GalleryPhoto]
    /// `POST /api/recognition/vectors`: vectors this phone made, for every
    /// other phone. Admins; 25 a call. Answers how many were written.
    func shareVectors(version: String, _ vectors: [SharedVector]) async throws -> Int

    /// The author removes their own post.
    func deletePost(postId: String) async throws
    /// Reports a thing. `reportId` is made once on the phone, so a retry is
    /// the same report. The server answers the same whatever it did.
    func report(_ report: Report) async throws
}

/// A report as the API takes it (`POST /api/v1/reports`).
struct Report: Equatable {
    let reportId: String
    /// `post`, `user` or `case` here; the API also takes `avatar` and `name`.
    let targetType: String
    let targetId: String
    let reason: ReportReason
    let note: String?
}

/// What `startPhoto` answered. No target: the server has the bytes already
/// (a retry after a lost answer).
struct Started {
    let status: Int
    let target: Presigned?
}

/// What storage was sent: its answer, how many bytes of photo went, and
/// whether the photo was made smaller for it (one queued before the app
/// sent photos at most `Pictures.longest` on a side).
struct Stored {
    let status: Int
    let bytes: Int
    let smaller: Bool
}

/// What `startPhoto` sends. A gallery photo sends no place at all.
struct PhotoStart {
    let encounterId: String
    let photoId: String
    let capturedAt: Date?
    let gallery: Bool
    let place: Fix?

    var body: [String: Any] {
        var body: [String: Any] = [
            "photoId": photoId,
            "contentType": "image/jpeg",
            "origin": gallery ? "gallery" : "camera",
        ]
        if let capturedAt {
            body["capturedAt"] = ISO8601DateFormatter().string(from: capturedAt)
        }
        if !gallery, let place {
            body["lat"] = place.lat
            body["lon"] = place.lon
            body["accuracyM"] = place.accuracyM
        }
        return body
    }
}

/// A member's answer to "Which cat?", as `_record_pick` in
/// src/admin/handler.py takes it. With the model's guess shown, the
/// answer goes with the cats shown first and the whole ranking, under the
/// model's version: that is how the model is scored, and "Not sure" and a
/// new cat are answers too. With no guess (no model, or a pick kept before
/// there was one), the cat chosen is the one cat shown, the ranking is
/// empty, and the model is "none" (`NO_MODEL` in web/social/scan.js); then
/// "Not sure" and a new cat send no pick at all, since the server refuses
/// a pick that shows nothing (as the web app sends none).
struct PickBody: Codable, Equatable {
    static let noModel = "none"

    /// The cat chosen; nil for "Not sure" and a new cat.
    let catId: String?
    let photoCount: Int
    /// The guess the member was shown. Absent from a pick kept before the
    /// app had a model.
    var guess: Guess?
    /// `unsure` or `new`; nil is a cat chosen.
    var choice: String?

    var body: [String: Any] {
        var body: [String: Any] = [
            "choice": choice ?? "cat",
            "photoCount": max(1, photoCount),
        ]
        if let catId {
            body["catId"] = catId
        }
        if let guess, !guess.shownIds.isEmpty {
            body["modelVersion"] = guess.version
            body["shown"] = guess.shownIds
            body["ranked"] = guess.ranked.map { ["catId": $0.catId, "score": ($0.score * 10000).rounded() / 10000] as [String: Any] }
        } else {
            body["modelVersion"] = PickBody.noModel
            body["shown"] = catId.map { [$0] } ?? []
            body["ranked"] = [Any]()
        }
        return body
    }
}

/// A new-cat proposal as `POST /api/v1/proposals` takes it
/// (docs/app-plan/04-api.md). `proposalId` is made once on the phone, so
/// sending it again is the same proposal; it becomes the cat's id if an
/// admin approves it. An answer not given is left out.
struct ProposalBody: Codable, Equatable {
    let proposalId: String
    let sessionId: String
    let nameIdea: String?
    let coat: String?
    /// A campus place's id, or "elsewhere".
    let regionId: String?
    let traits: [String]
    /// What the member says of the cat; nil when nothing. Absent from a
    /// proposal queued before this existed.
    var about: String? = nil

    var body: [String: Any] {
        var body: [String: Any] = [
            "proposalId": proposalId,
            "sessionId": sessionId,
        ]
        if let nameIdea, !nameIdea.isEmpty {
            body["nameIdea"] = nameIdea
        }
        if let coat {
            body["coat"] = coat
        }
        if let regionId {
            body["regionId"] = regionId
        }
        if !traits.isEmpty {
            body["traits"] = traits
        }
        if let about, !about.isEmpty {
            body["about"] = about
        }
        return body
    }
}

/// A post as `POST /api/v1/posts` takes it (docs/app-plan/04-api.md).
/// `postId` is made once on the phone, so sending it again is the same post.
struct PostBody: Codable, Equatable {
    let postId: String
    let sessionId: String
    /// Every photo of the encounter, in the order they were taken.
    var photoIds: [String]
    /// The cat chosen; nil for "Not sure" and for a new cat.
    let catId: String?
    /// The new cat's proposal, which goes first. Absent from a post kept
    /// before this existed.
    let proposalId: String?
    let text: String?
    let shareRegion: Bool

    var body: [String: Any] {
        var body: [String: Any] = [
            "postId": postId,
            "sessionId": sessionId,
            "photoIds": photoIds,
            "claim": catId.map { ["catId": $0] as Any } ?? proposalId.map { ["proposalId": $0] as Any } ?? NSNull(),
            "shareRegion": shareRegion,
        ]
        if let text, !text.isEmpty {
            body["text"] = text
        }
        return body
    }
}

/// A case as `POST /api/v1/cases` takes it (docs/app-plan/04-api.md,
/// "Cases"). `caseId` is made once on the phone, when the form opens, so
/// sending it again is the same case. No note: none is sent; no cat: none.
struct CaseBody: Codable, Equatable {
    let caseId: String
    let sessionId: String
    /// One to six photos of the encounter, in the order they were taken.
    let photoIds: [String]
    /// In the server's order (`CatCase.kinds`).
    let kinds: [String]
    let text: String?
    let urgency: String
    let canStay: String
    let catId: String?
    /// Where the phone was when "Send" was tapped, as exact as it gave it
    /// (CA3); nil with no position, and the case goes without one.
    var place: ExactPlace? = nil

    var body: [String: Any] {
        var body: [String: Any] = [
            "caseId": caseId,
            "sessionId": sessionId,
            "photoIds": photoIds,
            "kinds": kinds,
            "urgency": urgency,
            "canStay": canStay,
        ]
        if let text, !text.isEmpty {
            body["text"] = text
        }
        if let catId {
            body["catId"] = catId
        }
        if let place {
            body["place"] = ["lat": place.lat, "lon": place.lon, "accuracyM": place.accuracyM]
        }
        return body
    }
}

/// A feeding as `POST /api/v1/cats/{catId}/feedings` takes it
/// (docs/app-plan/04-api.md). `feedingId` is made once on the phone, when
/// the sheet opens, so sending it again is the same feeding. No spot
/// chosen: none is sent.
struct FeedingBody: Equatable {
    let feedingId: String
    let spotId: String?

    var body: [String: Any] {
        var body: [String: Any] = ["feedingId": feedingId]
        if let spotId {
            body["spotId"] = spotId
        }
        return body
    }
}

/// What `POST /me/avatar` answered.
struct AvatarStart: Equatable {
    let avatarId: String
    let target: Presigned
}

/// A presigned POST: the address and the form fields that go before the file.
struct Presigned: Equatable {
    let url: URL
    let fields: [String: String]
}

/// What a call failed with. `status` 0: the server was not reached.
struct ApiError: Error, Equatable {
    let status: Int
    /// The API's machine word (`not_admitted`, `terms_required`, ...).
    let code: String?
    /// Words for a person.
    let message: String
    /// The case as the server has it now, sent with a 409 `closed` to an
    /// action on a case; nil with any other answer.
    var current: CatCase? = nil
}

final class LiveBackend: Backend {
    private let auth: Auth
    private let trail: Trail

    init(auth: Auth, trail: Trail) {
        self.auth = auth
        self.trail = trail
    }

    func me() async throws -> Me {
        let json = try await call("GET", "/me", as: "me")
        guard let me = Read.me(json) else {
            throw ApiError(status: 200, code: nil, message: "The server's answer could not be read.")
        }
        return me
    }

    func feed(cursor: String?) async throws -> FeedPage {
        Read.page(try await call("GET", "/feed", cursor: cursor, as: "feed"))
    }

    func like(postId: String, on: Bool) async throws -> Int {
        let json = try await call(on ? "PUT" : "DELETE", "/posts/\(Auth.encode(postId))/like", as: on ? "like" : "unlike")
        return Read.int(json["likes"])
    }

    func acceptTerms(version: String) async throws -> Me {
        let json = try await call("POST", "/me/terms", body: ["version": version], as: "terms")
        guard let me = Read.me(json) else {
            throw ApiError(status: 200, code: nil, message: "The server's answer could not be read.")
        }
        return me
    }

    func deletePost(postId: String) async throws {
        _ = try await call("DELETE", "/posts/\(Auth.encode(postId))", as: "delete post")
    }

    func friends(period: FriendsPeriod) async throws -> [Friend] {
        Read.friends(try await call("GET", "/friends?period=\(period.rawValue)", as: "friends"))
    }

    func person(userId: String) async throws -> PersonDetail {
        let json = try await call("GET", "/users/\(Auth.encode(userId))", as: "person")
        guard let person = Read.personDetail(json) else {
            throw ApiError(status: 200, code: nil, message: "The server's answer could not be read.")
        }
        return person
    }

    func personPosts(userId: String, cursor: String?) async throws -> FeedPage {
        Read.page(try await call("GET", "/users/\(Auth.encode(userId))/posts", cursor: cursor, as: "person posts"))
    }

    func removeFriend(userId: String) async throws {
        _ = try await call("DELETE", "/friends/\(Auth.encode(userId))", as: "remove friend")
    }

    func block(userId: String) async throws {
        _ = try await call("PUT", "/blocks/\(Auth.encode(userId))", as: "block")
    }

    func blocks() async throws -> [Person] {
        Read.blocks(try await call("GET", "/blocks", as: "blocks"))
    }

    func unblock(userId: String) async throws {
        _ = try await call("DELETE", "/blocks/\(Auth.encode(userId))", as: "unblock")
    }

    func acceptInvite(code: String) async throws -> Person {
        let json = try await call("POST", "/invites/\(Auth.encode(code))/accept", body: [:], as: "invite accept")
        guard let body = json["person"] as? [String: Any], body["userId"] is String else {
            throw ApiError(status: 200, code: nil, message: "The server's answer could not be read.")
        }
        return Read.person(body)
    }

    func achievements() async throws -> Achievements {
        Read.achievements(try await call("GET", "/achievements", as: "achievements"))
    }

    func myProposals() async throws -> [Proposal] {
        Read.proposals(try await call("GET", "/me/proposals", as: "my proposals"))
    }

    func caseInfo() async throws -> CaseInfo {
        Read.caseInfo(try await call("GET", "/cases/info", as: "case info"))
    }

    /// The trail says "api: case 200 in … ms", or "api: case refused
    /// (not_ready)" with the server's word: never a kind, the note, a cat
    /// or an id.
    func openCase(_ body: CaseBody) async throws -> Int {
        let began = Date()
        do {
            let answer = try await exchange("POST", "/cases", body: body.body, as: "case", quiet: true)
            trail.mark("api: case \(answer.status) in \(Int(Date().timeIntervalSince(began) * 1000)) ms")
            return answer.status
        } catch let refusal as ApiError {
            if refusal.status == 0 {
                trail.mark("api: case not reached (\(refusal.code ?? "no answer"))")
            } else {
                trail.mark("api: case refused (\(refusal.code ?? "\(refusal.status)"))")
            }
            throw refusal
        }
    }

    func myCases() async throws -> [CatCase] {
        Read.cases(try await call("GET", "/cases/mine", as: "my cases"))
    }

    func catCase(id: String) async throws -> CatCase {
        let json = try await call("GET", "/cases/\(Auth.encode(id))", as: "case page")
        guard let body = json["case"] as? [String: Any], let read = Read.catCase(body) else {
            throw ApiError(status: 200, code: nil, message: "The server's answer could not be read.")
        }
        return read
    }

    func openCases() async throws -> [CatCase] {
        Read.cases(try await call("GET", "/cases", as: "open cases"))
    }

    /// The trail says "api: case going 200 in … ms", or "api: case going
    /// refused (closed)" with the server's word: never the case or who.
    func going(caseId: String, on: Bool) async throws -> CatCase {
        let answer = try await marked("case going") {
            try await self.exchange(on ? "PUT" : "DELETE", "/cases/\(Auth.encode(caseId))/going", as: "case going", quiet: true)
        }
        return try LiveBackend.caseOf(answer.json)
    }

    /// The trail says "api: case ok 200 in … ms", or "api: case ok refused
    /// (closed)".
    func catIsOK(caseId: String, on: Bool) async throws -> CatCase {
        let answer = try await marked("case ok") {
            try await self.exchange(on ? "PUT" : "DELETE", "/cases/\(Auth.encode(caseId))/ok", as: "case ok", quiet: true)
        }
        return try LiveBackend.caseOf(answer.json)
    }

    /// The trail says "api: case status 200 in … ms", or "api: case status
    /// refused (closed)" with the server's word: never the case or how it
    /// ended.
    func closeCase(id: String, outcome: String) async throws -> CatCase {
        let body: [String: Any] = ["status": "closed", "outcome": outcome]
        let answer = try await marked("case status") {
            try await self.exchange("PUT", "/cases/\(Auth.encode(id))/status", body: body, as: "case status", quiet: true)
        }
        return try LiveBackend.caseOf(answer.json)
    }

    func deleteCase(id: String) async throws {
        _ = try await marked("case delete") {
            try await self.exchange("DELETE", "/cases/\(Auth.encode(id))", as: "case delete", quiet: true)
        }
    }

    /// `{case}`, as every action on a case answers.
    private static func caseOf(_ json: [String: Any]) throws -> CatCase {
        guard let sent = json["case"] as? [String: Any], let read = Read.catCase(sent) else {
            throw ApiError(status: 200, code: nil, message: "The server's answer could not be read.")
        }
        return read
    }

    /// The trail says "api: case message 200 in … ms", or "api: case
    /// message refused (closed)": never the words or who wrote them.
    func sendCaseMessage(caseId: String, messageId: String, text: String) async throws -> CatCase.Message {
        let answer = try await marked("case message") {
            try await self.exchange(
                "POST", "/cases/\(Auth.encode(caseId))/messages",
                body: ["messageId": messageId, "text": text], as: "case message", quiet: true
            )
        }
        guard let sent = answer.json["message"] as? [String: Any], let read = Read.caseMessage(sent) else {
            throw ApiError(status: 200, code: nil, message: "The server's answer could not be read.")
        }
        return read
    }

    /// A write the trail marks by its kind alone: how long it took, or the
    /// server's word for a refusal.
    private func marked(
        _ name: String,
        _ send: () async throws -> (status: Int, json: [String: Any])
    ) async throws -> (status: Int, json: [String: Any]) {
        let began = Date()
        do {
            let answer = try await send()
            trail.mark("api: \(name) \(answer.status) in \(Int(Date().timeIntervalSince(began) * 1000)) ms")
            return answer
        } catch let refusal as ApiError {
            if refusal.status == 0 {
                trail.mark("api: \(name) not reached (\(refusal.code ?? "no answer"))")
            } else {
                trail.mark("api: \(name) refused (\(refusal.code ?? "\(refusal.status)"))")
            }
            throw refusal
        }
    }

    func rename(_ displayName: String) async throws -> Me {
        try LiveBackend.me(try await call("PATCH", "/me", body: ["displayName": displayName], as: "rename"))
    }

    func chooseUsername(_ username: String) async throws -> Me {
        try LiveBackend.me(try await call("PUT", "/me/username", body: ["username": username], as: "username"))
    }

    func setCaseAlerts(_ on: Bool) async throws -> Me {
        try LiveBackend.me(try await call("PATCH", "/me", body: ["caseAlerts": on], as: "case alerts"))
    }

    func myPosts() async throws -> FeedPage {
        let page = Read.page(try await call("GET", "/me/posts", as: "my posts"))
        return FeedPage(posts: page.posts, cursor: nil)
    }

    func deleteAccount(confirm: String) async throws -> Bool {
        let json = try await call("DELETE", "/me", body: ["confirm": confirm], as: "delete account")
        return (json["deleting"] as? Bool) == true
    }

    func startAvatar() async throws -> AvatarStart {
        let json = try await call("POST", "/me/avatar", body: [:], as: "avatar")
        let upload = json["upload"] as? [String: Any]
        guard let avatarId = json["avatarId"] as? String, let address = Read.url(upload?["url"]) else {
            throw ApiError(status: 200, code: nil, message: "The server's answer could not be read.")
        }
        var fields: [String: String] = [:]
        for (name, value) in (upload?["fields"] as? [String: Any]) ?? [:] {
            fields[name] = "\(value)"
        }
        return AvatarStart(avatarId: avatarId, target: Presigned(url: address, fields: fields))
    }

    func uploadAvatar(_ jpeg: Data, to target: Presigned) async throws -> Int {
        let boundary = "bgucats-\(UUID().uuidString)"
        var request = URLRequest(url: target.url)
        request.httpMethod = "POST"
        // 200 KB at most: it gives up as every call does.
        request.timeoutInterval = 20
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "content-type")
        let began = Date()
        let response: URLResponse
        do {
            (_, response) = try await URLSession.shared.upload(
                for: request, from: LiveBackend.form(target.fields, data: jpeg, boundary: boundary)
            )
        } catch {
            trail.mark("api: avatar upload not reached (\(Auth.kind(error)))")
            throw ApiError(status: 0, code: Auth.kind(error), message: "The photo did not reach storage. Check the connection and try again.")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        trail.mark("api: avatar upload \(status) in \(Int(Date().timeIntervalSince(began) * 1000)) ms")
        guard (200..<300).contains(status) else {
            throw ApiError(status: status, code: "storage", message: "Storage refused the photo (\(status)).")
        }
        return status
    }

    func completeAvatar(avatarId: String) async throws -> Me {
        try LiveBackend.me(try await call("POST", "/me/avatar/\(Auth.encode(avatarId))/complete", body: [:], as: "avatar complete"))
    }

    func removeAvatar() async throws -> Me {
        try LiveBackend.me(try await call("DELETE", "/me/avatar", as: "remove avatar"))
    }

    private static func me(_ json: [String: Any]) throws -> Me {
        guard let me = Read.me(json) else {
            throw ApiError(status: 200, code: nil, message: "The server's answer could not be read.")
        }
        return me
    }

    func report(_ report: Report) async throws {
        var body: [String: Any] = [
            "reportId": report.reportId,
            "targetType": report.targetType,
            "targetId": report.targetId,
            "reason": report.reason.rawValue,
        ]
        if let note = report.note {
            body["note"] = note
        }
        _ = try await call("POST", "/reports", body: body, as: "report")
    }

    func createEncounter(id: String, place: Fix?) async throws -> Int {
        var body: [String: Any] = ["sessionId": id]
        if let place {
            body["lat"] = place.lat
            body["lon"] = place.lon
            body["accuracyM"] = place.accuracyM
        }
        return try await exchange("POST", "/encounters", base: "/api", body: body, as: "encounter", quiet: true).status
    }

    func startPhoto(_ photo: PhotoStart) async throws -> Started {
        let (status, json) = try await exchange(
            "POST", "/encounters/\(Auth.encode(photo.encounterId))/media",
            base: "/api", body: photo.body, as: "media", quiet: true
        )
        if (json["done"] as? Bool) == true {
            return Started(status: status, target: nil)
        }
        let upload = json["upload"] as? [String: Any]
        guard let address = Read.url(upload?["url"]) else {
            throw ApiError(status: 200, code: nil, message: "The server's answer could not be read.")
        }
        var fields: [String: String] = [:]
        for (name, value) in (upload?["fields"] as? [String: Any]) ?? [:] {
            fields[name] = "\(value)"
        }
        return Started(status: status, target: Presigned(url: address, fields: fields))
    }

    func upload(_ file: URL, to target: Presigned, progress: @escaping @Sendable (Double) -> Void) async throws -> Stored {
        let boundary = "bgucats-\(UUID().uuidString)"
        // Read, made smaller if it was queued at full size, and wrapped,
        // away from the screen's thread. The queue's own copy is never
        // written again.
        let (form, bytes, smaller) = try await Task.detached(priority: .utility) { () -> (Data, Int, Bool) in
            let kept = try Data(contentsOf: file)
            let sent = Pictures.sendable(kept)
            return (LiveBackend.form(target.fields, data: sent, boundary: boundary), sent.count, sent.count < kept.count)
        }.value
        var request = URLRequest(url: target.url)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "content-type")
        // Through iOS's background transfers: it goes on when the app
        // leaves the screen (`BackgroundUploads`).
        let photoId = file.deletingPathExtension().lastPathComponent
        let status: Int
        do {
            status = try await BackgroundUploads.shared.send(photoId, request: request, form: form, progress: progress)
        } catch {
            throw ApiError(status: 0, code: Auth.kind(error), message: "The upload did not reach storage.")
        }
        guard (200..<300).contains(status) else {
            throw ApiError(status: status, code: "storage", message: "Storage refused the upload (\(status)).")
        }
        return Stored(status: status, bytes: bytes, smaller: smaller)
    }

    func complete(photoId: String) async throws -> Int {
        try await exchange("POST", "/photos/\(Auth.encode(photoId))/complete", base: "/api", body: [:], as: "complete", quiet: true).status
    }

    func pick(encounterId: String, _ pick: PickBody) async throws -> Int {
        try await exchange("POST", "/encounters/\(Auth.encode(encounterId))/pick", base: "/api", body: pick.body, as: "pick", quiet: true).status
    }

    func vectors(version: String, after: String?) async throws -> VectorPage {
        var query = "/recognition/vectors?version=" + Auth.encode(version)
        if let after {
            query += "&after=" + Auth.encode(after)
        }
        return VectorPage.read(try await exchange("GET", query, base: "/api", as: "vectors").json)
    }

    func gallery() async throws -> [GalleryPhoto] {
        GalleryPhoto.list(try await exchange("GET", "/recognition/gallery", base: "/api", as: "gallery").json)
    }

    func shareVectors(version: String, _ vectors: [SharedVector]) async throws -> Int {
        let body: [String: Any] = [
            "modelVersion": version,
            "vectors": vectors.map { ["photoId": $0.photoId, "vector": Vectors.encode($0.vector)] },
        ]
        return Read.int(try await exchange("POST", "/recognition/vectors", base: "/api", body: body, as: "share vectors").json["written"])
    }

    func propose(_ proposal: ProposalBody) async throws -> Int {
        try await exchange("POST", "/proposals", body: proposal.body, as: "proposal", quiet: true).status
    }

    func post(_ post: PostBody) async throws -> Int {
        try await exchange("POST", "/posts", body: post.body, as: "post", quiet: true).status
    }

    func cats() async throws -> [Cat] {
        try await catList().cats
    }

    func catList() async throws -> CatList {
        Read.catList(try await call("GET", "/cats", as: "cats"))
    }

    func cat(id: String) async throws -> CatDetail {
        let json = try await call("GET", "/cats/\(Auth.encode(id))", as: "cat")
        guard let cat = Read.catDetail(json) else {
            throw ApiError(status: 200, code: nil, message: "The server's answer could not be read.")
        }
        return cat
    }

    func catPosts(id: String, cursor: String?) async throws -> FeedPage {
        Read.page(try await call("GET", "/cats/\(Auth.encode(id))/posts", cursor: cursor, as: "cat posts"))
    }

    func meCats() async throws -> [String: Met] {
        Read.meCats(try await call("GET", "/me/cats", as: "my cats"))
    }

    func names(catId: String) async throws -> Poll {
        try LiveBackend.poll(try await call("GET", "/cats/\(Auth.encode(catId))/names", as: "names"))
    }

    func suggest(catId: String, name: String) async throws -> Poll {
        try LiveBackend.poll(try await call("POST", "/cats/\(Auth.encode(catId))/names", body: ["name": name], as: "suggest"))
    }

    func vote(catId: String, nameKey: String) async throws -> Poll {
        try LiveBackend.poll(try await call("PUT", "/cats/\(Auth.encode(catId))/vote", body: ["nameKey": nameKey], as: "vote"))
    }

    func unvote(catId: String) async throws -> Poll {
        try LiveBackend.poll(try await call("DELETE", "/cats/\(Auth.encode(catId))/vote", as: "unvote"))
    }

    /// The trail says "api: feeding 200 in … ms", or "api: feeding refused
    /// (too_soon)" with the server's word: never which cat or which spot.
    func logFeeding(catId: String, _ feeding: FeedingBody) async throws -> Date? {
        let began = Date()
        do {
            let answer = try await exchange("POST", "/cats/\(Auth.encode(catId))/feedings", body: feeding.body, as: "feeding", quiet: true)
            trail.mark("api: feeding \(answer.status) in \(Int(Date().timeIntervalSince(began) * 1000)) ms")
            return Read.date(answer.json["lastFedAt"])
        } catch let refusal as ApiError {
            if refusal.status == 0 {
                trail.mark("api: feeding not reached (\(refusal.code ?? "no answer"))")
            } else {
                trail.mark("api: feeding refused (\(refusal.code ?? "\(refusal.status)"))")
            }
            throw refusal
        }
    }

    private static func poll(_ json: [String: Any]) throws -> Poll {
        guard let poll = Read.poll(json) else {
            throw ApiError(status: 200, code: nil, message: "The server's answer could not be read.")
        }
        return poll
    }

    /// A presigned POST's body: its fields, then the file, which S3 wants last.
    static func form(_ fields: [String: String], data: Data, boundary: String) -> Data {
        var form = Data()
        func line(_ text: String) {
            form.append(Data((text + "\r\n").utf8))
        }
        for name in fields.keys.sorted() {
            line("--\(boundary)")
            line("Content-Disposition: form-data; name=\"\(name)\"")
            line("")
            line(fields[name] ?? "")
        }
        line("--\(boundary)")
        line("Content-Disposition: form-data; name=\"file\"; filename=\"photo.jpg\"")
        line("Content-Type: image/jpeg")
        line("")
        form.append(data)
        line("")
        line("--\(boundary)--")
        return form
    }

    /// One call. `name` is what the trail calls it: the kind of call, never
    /// its address, which can carry an id. `quiet`: the caller marks the
    /// trail itself (the upload queue, which says "upload: media 200").
    private func call(_ method: String, _ path: String, cursor: String? = nil, body: [String: Any]? = nil, as name: String) async throws -> [String: Any] {
        try await exchange(method, path, cursor: cursor, body: body, as: name).json
    }

    /// `call`, answering the status too, on either API (`base`), with a
    /// JSON body if there is one.
    private func exchange(
        _ method: String,
        _ path: String,
        base: String = "/api/v1",
        cursor: String? = nil,
        body: [String: Any]? = nil,
        as name: String,
        quiet: Bool = false
    ) async throws -> (status: Int, json: [String: Any]) {
        let token: String
        switch await auth.pass() {
        case .token(let fresh):
            token = fresh
        case .signedOut:
            throw ApiError(status: 401, code: "signed_out", message: "Your sign-in ended. Sign in again.")
        case .notNow:
            throw ApiError(status: 0, code: nil, message: "The server could not be reached. Check the connection and try again.")
        }
        var address = Site.origin.absoluteString + base + path
        if let cursor {
            address += "?cursor=" + Auth.encode(cursor)
        }
        guard let url = URL(string: address) else {
            throw ApiError(status: 0, code: nil, message: "The request could not be made.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        // A request that hangs on a weak signal must not hold a screen for
        // ever. API Gateway gives up at thirty seconds anyway.
        request.timeoutInterval = 20
        request.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
        if let body {
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "content-type")
        }

        let began = Date()
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            if !quiet {
                let kind = Auth.kind(error)
                trail.mark(kind == "cancelled" ? "api: \(name) cancelled, left before the answer" : "api: \(name) not reached (\(kind))")
            }
            throw ApiError(status: 0, code: Auth.kind(error), message: "The server could not be reached. Check the connection and try again.")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if !quiet {
            trail.mark("api: \(name) \(status) in \(Int(Date().timeIntervalSince(began) * 1000)) ms")
        }

        let json = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]) ?? [:]
        if status == 401 {
            // The server no longer takes this token. The tabs must not
            // stay up over calls that can only fail: the session is told.
            auth.ended("the API answered 401")
            throw ApiError(status: 401, code: "signed_out", message: "Your sign-in ended. Sign in again.")
        }
        if status == 403 && (json["code"] as? String) == "gone" {
            // The account is being deleted (`_require_usable`): every call
            // will answer this. The session ends, with its own sentence.
            auth.accountGone()
            throw ApiError(status: 403, code: "gone", message: Session.deletedNote)
        }
        guard (200..<300).contains(status) else {
            throw ApiError(
                status: status,
                code: json["code"] as? String,
                message: (json["error"] as? String) ?? "The request failed (\(status)).",
                // A move someone made first answers the case as it is now.
                current: status == 409 ? (json["case"] as? [String: Any]).flatMap(Read.catCase) : nil
            )
        }
        return (status, json)
    }
}

/// For UI tests: a made-up member and three made-up posts, the same every
/// time; the member wrote the second. No network. The capture routes are
/// played, and what they were asked is kept in `record` for the test to read
/// (App info shows it).
final class StandInBackend: Backend {
    private let start: Date
    private let gate: StandInGate
    /// The test asked for a sign-in that ends at the first like.
    private let ends: Bool
    /// "-uploadFailsOnce": the second photo's upload times out once.
    private let failsOnce: Bool
    /// "-offline": no capture call reaches the server.
    private let offline: Bool
    /// "-postNotReadyOnce": the first post is answered `not_ready`, as
    /// when a photo is still being processed.
    private let notReadyOnce: Bool
    private var answeredNotReady = false
    /// "-achievementsFail": `GET /achievements` answers 503, every time.
    private let achievementsFail: Bool
    /// "-feedingOff": the account's `feeding` flag is off.
    private let feedingOff: Bool
    /// "-noProposals": the member has proposed no new cat before this run.
    private let noProposals: Bool
    /// "-casesOff": the account's `cases` flag is off (`cases.open`
    /// false), and every cases route answers 404.
    private let casesOff: Bool
    /// "-casesNotReady": no number to call is set, so no case can be opened.
    private let casesNotReady: Bool
    /// "-noCases": the member opened no case before this run.
    private let noCases: Bool
    /// "-admin": the member is an admin (`role`), who closes a case alone
    /// and reads who reported it and where the cat is.
    private let admin: Bool
    /// "-noOpenCases": no case is open; the closed ones are still there.
    private let noOpenCases: Bool
    /// What was done to cases in this run, by case: its status, how it
    /// ended and the history's new steps; and the messages written.
    private var moved: [String: (status: String, outcome: String?, steps: [[String: Any]])] = [:]
    private var written: [String: [[String: Any]]] = [:]
    /// Who is going and who says the cat is OK, by case, as this run left
    /// them; and the cases the member deleted.
    private var goingBy: [String: [String]] = [:]
    private var okBy: [String: [String]] = [:]
    private var casesDeleted: Set<String> = []
    /// The volunteers' switch (`cases.alerts`), off until turned on.
    private var caseAlerts = false
    /// The cases opened in this run, newest first, as `case_view` writes
    /// them; and their numbers, so the record says "case 1", never an id.
    private var opened: [[String: Any]] = []
    private var caseNumbers: [String: Int] = [:]
    /// The feedings logged here, by cat: the cat's new "last fed".
    private var fed: [String: Date] = [:]
    /// The posts made, newest first: the feed shows them above the rest.
    private var posted: [Post] = []
    private var liked: Set<String> = []
    /// The made-up member has accepted the terms ("-termsRequired": not).
    private var accepted: Bool
    /// "-termsChanged": the terms changed after the account was read, so
    /// the first `me()` says nothing is required and the first like is
    /// refused all the same.
    private var stale: Bool
    private var failed = false
    private let lock = NSLock()
    /// Photos by the order they were first recorded in, so the record says
    /// "photo 2", never an id.
    private var numbers: [String: Int] = [:]
    /// Proposals likewise, and the encounter each is for.
    private var proposals: [String: (number: Int, sessionId: String)] = [:]
    /// The proposals made in this run, newest first, as `proposal_view`
    /// writes them: My proposals lists them above the made-up ones.
    private var proposed: [[String: Any]] = []
    private var kept: [String] = []
    private var deleted: Set<String> = []
    /// What was reported, for a test that wants to know.
    private(set) var reports: [Report] = []
    /// The name polls, by cat (`StandInBackend.madeUpPolls`), and the
    /// member's vote on each.
    private var polls = StandInBackend.madeUpPolls
    private var votes: [String: String] = [:]
    /// The member's account as the profile changed it.
    private var displayName = "Test Member"
    private var username = "test.member"
    private var namePending = false
    /// The profile photo: the number of the picture shown (nil: none), and
    /// whether it waits to be checked. Pictures are numbered as they are
    /// started, so the record says "avatar 2", never an id.
    private var avatar: Int?
    private var avatarPending = false
    private var avatars: [String: Int] = [:]
    private var avatarBytes: [Int: Data] = [:]
    /// The member's friends as removing and blocking left them, and whom
    /// they blocked (and in what order, newest first, for `blocks`).
    private var friendIds: Set<String> = Set(StandInBackend.madeUpFriends.map(\.person.userId))
    private var blocked: Set<String> = []
    private var blockedOrder: [String] = []

    init(
        start: Date,
        gate: StandInGate,
        ends: Bool = false,
        termsRequired: Bool = false,
        termsChanged: Bool = false,
        failsOnce: Bool = false,
        offline: Bool = false,
        notReadyOnce: Bool = false,
        achievementsFail: Bool = false,
        feedingOff: Bool = false,
        noProposals: Bool = false,
        casesOff: Bool = false,
        casesNotReady: Bool = false,
        noCases: Bool = false,
        admin: Bool = false,
        noOpenCases: Bool = false
    ) {
        self.start = start
        self.admin = admin
        self.noOpenCases = noOpenCases
        self.casesOff = casesOff
        self.casesNotReady = casesNotReady
        self.noCases = noCases
        self.achievementsFail = achievementsFail
        self.feedingOff = feedingOff
        self.noProposals = noProposals
        self.gate = gate
        self.ends = ends
        self.accepted = !(termsRequired || termsChanged)
        self.stale = termsChanged
        self.failsOnce = failsOnce
        self.offline = offline
        self.notReadyOnce = notReadyOnce
    }

    /// The made-up campus: three cats, one of them with no name yet, no
    /// place, no coat, no description and no grade; the member met the
    /// first twice and the others never.
    static let campus = [
        Cat(
            id: "c1", name: "Mitzi", cover: URL(string: "standin://photo/cat-mitzi"),
            coverMedium: URL(string: "standin://photo/cat-mitzi"),
            nameSource: "poll", regionId: "library", coat: "calico", gpa: 4.0, posts: 1, likes: 3
        ),
        Cat(
            id: "c2", name: "Shachor", cover: URL(string: "standin://photo/cat-shachor"),
            coverMedium: URL(string: "standin://photo/cat-shachor"),
            nameSource: "admin", regionId: "engineering", coat: "black", gpa: 2.6, posts: 1, likes: 11
        ),
        Cat(
            id: "c3", name: nil, cover: URL(string: "standin://photo/cat-three"),
            coverMedium: URL(string: "standin://photo/cat-three"),
            nameSource: "none", posts: 0, likes: 0
        ),
    ]

    /// A made-up friend: no real name, cats found this month and in all,
    /// how many days they have been friends, and friends in common.
    private struct MadeUpFriend {
        let person: Person
        let month: Int
        let all: Int
        let days: Double
        let mutual: Int
    }

    /// Four friends, the first two the authors of the feed's other posts.
    /// With the member (4 this month, 7 in all) the podium is First
    /// Tester, the member and Second Tester this month, and Second Tester,
    /// First Tester and the member in all.
    private static let madeUpFriends = [
        MadeUpFriend(person: Person(userId: "u-a", username: "first.tester", displayName: "First Tester", avatar: nil), month: 6, all: 9, days: 240, mutual: 2),
        MadeUpFriend(person: Person(userId: "u-b", username: "second.tester", displayName: "Second Tester", avatar: nil), month: 2, all: 14, days: 60, mutual: 1),
        MadeUpFriend(person: Person(userId: "u-c", username: "third.tester", displayName: "Third Tester", avatar: nil), month: 0, all: 3, days: 20, mutual: 0),
        MadeUpFriend(person: Person(userId: "u-d", username: "fourth.tester", displayName: "Fourth Tester", avatar: nil), month: 1, all: 1, days: 10, mutual: 0),
    ]

    /// The friend whose account went between the list and a tap on them:
    /// their page answers `gone`.
    private static let leaving = "u-d"

    /// Whoever's link the member pastes (`goodCode`): not a friend until
    /// then. No real name.
    private static let invitedFriend = MadeUpFriend(
        person: Person(userId: "u-e", username: "fifth.tester", displayName: "Fifth Tester", avatar: nil),
        month: 0, all: 2, days: 0, mutual: 0
    )

    /// The invite codes the stand-in knows, shaped as the server makes
    /// them (ten of `INVITE_ALPHABET`): the member's own, one whose owner
    /// becomes a friend, and one that is gone. Any other is gone too, as
    /// on the server.
    static let ownCode = "mykey23456"
    static let goodCode = "newmate234"
    static let goneCode = "deadkey234"

    /// Everyone who can be a friend: the four, and the one invited.
    private static var everyone: [MadeUpFriend] {
        madeUpFriends + [invitedFriend]
    }

    /// The member as others see them. Called under the lock.
    private var memberPerson: Person {
        Person(
            userId: "u-test",
            username: username,
            displayName: displayName,
            avatar: avatar.map { URL(string: "standin://photo/avatar-\($0)")! }
        )
    }

    /// As `_get_friends`: most found first, then by name, then by id.
    func friends(period: FriendsPeriod) async throws -> [Friend] {
        try await reach()
        return lock.withLock { () -> [Friend] in
            let member = Friend(person: memberPerson, found: period == .month ? 4 : 7, me: true)
            let rows = StandInBackend.everyone
                .filter { friendIds.contains($0.person.userId) }
                .map { Friend(person: $0.person, found: period == .month ? $0.month : $0.all, me: false) }
            return ([member] + rows).sorted { first, second in
                (first.found, second.person.displayName.lowercased(), second.person.userId)
                    > (second.found, first.person.displayName.lowercased(), first.person.userId)
            }
        }
    }

    /// As `_get_user`: the member's own page, a friend's, or `gone` for the
    /// one who left and for anyone blocked.
    func person(userId: String) async throws -> PersonDetail {
        try await reach()
        return try lock.withLock { () -> PersonDetail in
            if userId == "u-test" {
                return PersonDetail(person: memberPerson, found: 7, me: true, friend: false, friendSince: nil, mutual: nil)
            }
            guard let made = StandInBackend.everyone.first(where: { $0.person.userId == userId }),
                  userId != StandInBackend.leaving, !blocked.contains(userId)
            else {
                throw ApiError(status: 404, code: "gone", message: "no such person")
            }
            let friend = friendIds.contains(userId)
            return PersonDetail(
                person: made.person,
                found: made.all,
                me: false,
                friend: friend,
                friendSince: friend ? start.addingTimeInterval(-made.days * 86400) : nil,
                mutual: made.mutual
            )
        }
    }

    /// Their visible posts, as `_user_posts`.
    func personPosts(userId: String, cursor: String?) async throws -> FeedPage {
        try await reach()
        let (made, hidden) = lock.withLock { (posted, blocked.contains(userId) || userId == StandInBackend.leaving) }
        if hidden {
            throw ApiError(status: 404, code: "gone", message: "no such person")
        }
        let theirs = (made + madeUp).filter { post in
            post.author.userId == userId && !deleted.contains(post.id) && (post.state ?? "visible") == "visible"
        }
        return FeedPage(posts: theirs, cursor: nil)
    }

    /// Recorded as "unfriend u-c": a made-up id, never a name.
    func removeFriend(userId: String) async throws {
        try await reach()
        lock.withLock {
            kept.append("unfriend \(userId)")
            _ = friendIds.remove(userId)
        }
    }

    /// Recorded as "block u-b". The friendship ends with it, and their
    /// posts leave the feed and a cat's posts, as on the server.
    func block(userId: String) async throws {
        try await reach()
        lock.withLock {
            kept.append("block \(userId)")
            blocked.insert(userId)
            blockedOrder.removeAll { $0 == userId }
            blockedOrder.insert(userId, at: 0)
            _ = friendIds.remove(userId)
        }
    }

    /// Recorded as "list blocks": the people blocked, newest first, as
    /// `_get_blocks`.
    func blocks() async throws -> [Person] {
        try await reach()
        return lock.withLock { () -> [Person] in
            kept.append("list blocks")
            return blockedOrder.compactMap { id in
                StandInBackend.everyone.first { $0.person.userId == id }?.person
            }
        }
    }

    /// Recorded as "unblock u-b". Both sides of the block go, and nothing
    /// else: they are not friends again, as on the server.
    func unblock(userId: String) async throws {
        try await reach()
        lock.withLock {
            kept.append("unblock \(userId)")
            _ = blocked.remove(userId)
            blockedOrder.removeAll { $0 == userId }
        }
    }

    /// Recorded as "invite accept <code>": the made-up code as it was sent,
    /// so a test sees a whole link and a bare code send the same one. As
    /// `_accept_invite`: the terms first, `own_invite` for the member's
    /// own, `gone` for any code but the good one, and the same answer when
    /// they are friends already.
    func acceptInvite(code: String) async throws -> Person {
        try await reach()
        try termsFirst()
        keep("invite accept \(code)")
        switch code {
        case StandInBackend.ownCode:
            throw ApiError(status: 409, code: "own_invite", message: "this is your own invite")
        case StandInBackend.goodCode:
            let made = StandInBackend.invitedFriend.person
            lock.withLock { _ = friendIds.insert(made.userId) }
            return made
        default:
            throw ApiError(status: 404, code: "gone", message: "this invite does not work")
        }
    }

    /// The member's achievements as the server would write them, read by
    /// the app's own reader: part-way through level 2 (120 points, 80 to
    /// level 3), two badges earned and four locked, encounters on the
    /// second tile (no feeding flag, so no "Snack Giver" and no feeding
    /// rule), and a badge and a rule this app does not know, which the
    /// page leaves out.
    static var madeUpAchievements: [String: Any] {
        [
            "points": 120,
            "level": ["level": 2, "from": 50, "next": 200] as [String: Any],
            "counters": ["catsMet": 7, "encounters": 12, "posts": 24] as [String: Any],
            "badges": [
                ["id": "first-meow", "earned": true, "at": "2026-10-02T09:12:00.000000Z"],
                ["id": "night-owl", "earned": true, "at": "2026-11-20T22:40:00.000000Z"],
                ["id": "explorer", "earned": false, "at": NSNull()],
                ["id": "name-giver", "earned": false, "at": NSNull()],
                ["id": "deans-list", "earned": false, "at": NSNull()],
                ["id": "cat-whisperer", "earned": false, "at": NSNull()],
                ["id": "critic", "earned": true, "at": "2026-11-01T12:00:00.000000Z"],
            ] as [[String: Any]],
            "rules": [
                ["id": "post", "points": 5],
                ["id": "grade", "points": 1],
            ] as [[String: Any]],
        ]
    }

    /// The member's earlier proposals as `proposal_view` writes them,
    /// newest first: one of each status, then one with a status this app
    /// does not know and every other field left out. The approved one
    /// became the cat with no name yet (`c3`; on the server its id would
    /// be the proposal's own); the merged one is Shachor. The rejected
    /// one's place is an id this app does not know.
    static var madeUpProposals: [[String: Any]] {
        [
            [
                "proposalId": "01JC0000000000000000000PR4", "sessionId": "01JC0000000000000000000SE4",
                "nameIdea": "Tofu", "coat": "ginger", "regionId": "union", "traits": ["friendly"],
                "status": "open", "catId": NSNull(), "createdAt": "2026-11-16T10:00:00.000000Z",
            ],
            [
                "proposalId": "01JC0000000000000000000PR3", "sessionId": "01JC0000000000000000000SE3",
                "nameIdea": "", "coat": "white", "regionId": "dorms", "traits": [String](),
                "status": "approved", "catId": "c3", "createdAt": "2026-11-10T10:00:00.000000Z",
            ],
            [
                "proposalId": "01JC0000000000000000000PR2", "sessionId": "01JC0000000000000000000SE2",
                "nameIdea": "Pecan", "coat": "black", "regionId": "engineering", "traits": [String](),
                "status": "merged", "catId": "c2", "createdAt": "2026-11-03T10:00:00.000000Z",
            ],
            [
                "proposalId": "01JC0000000000000000000PR1", "sessionId": "01JC0000000000000000000SE1",
                "nameIdea": "Biscuit", "coat": NSNull(), "regionId": "old-quad", "traits": [String](),
                "status": "rejected", "catId": NSNull(), "createdAt": "2026-10-28T10:00:00.000000Z",
            ],
            ["nameIdea": "Crumb", "status": "withdrawn"],
        ]
    }

    /// Recorded as "my proposals": those made in this run, newest first,
    /// then the made-up ones ("-noProposals": none of them).
    func myProposals() async throws -> [Proposal] {
        try await reach()
        let made = lock.withLock { () -> [[String: Any]] in
            kept.append("my proposals")
            return proposed
        }
        return Read.proposals(["proposals": made + (noProposals ? [] : StandInBackend.madeUpProposals)])
    }

    /// The made-up number to call and who answers it: no real one.
    static let callNumber = "050-000-0000"
    static let callLabel = "The made-up campus cat line"

    /// What every cases route answers with the account's `cases` flag off.
    private func inCircle() throws {
        if casesOff {
            throw ApiError(status: 404, code: "not_found", message: "not found")
        }
    }

    /// As `_cases_info`: ready with the made-up number, or not ready under
    /// "-casesNotReady".
    func caseInfo() async throws -> CaseInfo {
        try await reach()
        try inCircle()
        keep("case info")
        if casesNotReady {
            return CaseInfo(ready: false, number: nil, label: nil)
        }
        return CaseInfo(ready: true, number: StandInBackend.callNumber, label: StandInBackend.callLabel)
    }

    /// As `_create_case`: the terms first, the same id again answers the
    /// same case, `not_ready` with no number, `uploading` (425) for a photo
    /// whose record the stand-in has not been sent, the server's lists
    /// checked, three a day. Recorded as "case 1 kinds hurt urgency now
    /// stay stay cat c1 photos 1 no-note": made-up ids and the server's
    /// words, never the note.
    func openCase(_ body: CaseBody) async throws -> Int {
        try await reach()
        try inCircle()
        try termsFirst()
        if lock.withLock({ caseNumbers[body.caseId] != nil }) {
            keep("case again")
            return 200
        }
        if casesNotReady {
            keep("case not_ready")
            throw ApiError(status: 409, code: "not_ready", message: "cases cannot be opened until a number to call is set")
        }
        let photos = lock.withLock { body.photoIds.map { numbers[$0] } }
        guard !photos.contains(where: { $0 == nil }) else {
            keep("case uploading")
            throw ApiError(status: 425, code: "uploading", message: "a photo is still on its way")
        }
        guard ScanFlow.isUlid(body.caseId), body.photoIds.count <= CatCase.photoLimit, !body.photoIds.isEmpty,
              !body.kinds.isEmpty, body.kinds.allSatisfy({ CatCase.kinds.contains($0) }),
              CatCase.urgencies.contains(body.urgency), CatCase.stays.contains(body.canStay),
              ScanFlow.length(body.text ?? "") <= CatCase.textLimit
        else {
            keep("case refused")
            throw ApiError(status: 400, code: nil, message: "the case's answers are not ones the server takes")
        }
        let full = lock.withLock { caseNumbers.count >= 3 }
        if full {
            keep("case rate_limited")
            throw ApiError(status: 429, code: "rate_limited", message: "three cases a day")
        }
        let at = ISO8601DateFormatter().string(from: start)
        var made: [String: Any] = [:]
        made["caseId"] = body.caseId
        made["sessionId"] = body.sessionId
        made["status"] = "sent"
        made["kinds"] = body.kinds
        made["text"] = body.text ?? ""
        made["urgency"] = body.urgency
        made["canStay"] = body.canStay
        if let cat = StandInBackend.campus.first(where: { $0.id == body.catId }) {
            var named: [String: Any] = ["catId": cat.id, "cover": ["thumb": cat.cover?.absoluteString ?? ""]]
            named["name"] = cat.name.map { $0 as Any } ?? NSNull()
            made["cat"] = named
        } else {
            made["cat"] = NSNull()
        }
        made["photos"] = body.photoIds.map { id -> [String: String] in
            ["photoId": id, "thumb": "standin://photo/\(id)", "medium": "standin://photo/\(id)"]
        }
        made["createdAt"] = at
        made["history"] = [["status": "sent", "at": at]]
        made["outcome"] = NSNull()
        made["call"] = ["number": StandInBackend.callNumber, "label": StandInBackend.callLabel]
        if let place = body.place {
            guard (-90...90).contains(place.lat), (-180...180).contains(place.lon), place.accuracyM > 0, place.accuracyM <= 5000 else {
                keep("case refused")
                throw ApiError(status: 400, code: nil, message: "not a place the server takes")
            }
            made["place"] = ["lat": place.lat, "lon": place.lon, "accuracyM": place.accuracyM]
        }
        let number = lock.withLock { () -> Int in
            let count = caseNumbers.count + 1
            caseNumbers[body.caseId] = count
            opened.insert(made, at: 0)
            return count
        }
        let shown = photos.compactMap { $0 }.map(String.init).joined(separator: " ")
        let note = (body.text ?? "").isEmpty ? "no-note" : "note"
        keep("case \(number) kinds \(body.kinds.joined(separator: ",")) urgency \(body.urgency) stay \(body.canStay) cat \(body.catId ?? "none") photos \(shown) \(note)")
        // Whether a place came, never where: the walk asks for this line.
        keep(body.place == nil ? "case \(number) no place" : "case \(number) place")
        return 200
    }

    /// The member's earlier cases as `case_view` writes them, newest first:
    /// one in each status, the closed one with how it ended, then one with
    /// a status and an outcome this app does not know and little else.
    /// Times hang on the stand-in's clock; the number is the made-up one.
    private var madeUpCases: [[String: Any]] {
        let mitzi: [String: Any] = ["catId": "c1", "name": "Mitzi", "cover": ["thumb": "standin://photo/cat-mitzi"]]
        let shachor: [String: Any] = ["catId": "c2", "name": "Shachor", "cover": ["thumb": "standin://photo/cat-shachor"]]
        let unknown: [String: Any] = [
            "caseId": "01JC0000000000000000000CA0",
            "status": "paused",
            "outcome": "adopted",
            "history": [["status": "paused"]],
        ]
        return [
            madeUpCase(
                "CA4", status: "sent", kinds: ["eyes"], text: "", urgency: "today", stay: "no", cat: nil,
                photos: ["k4"], steps: [("sent", 3)], outcome: nil
            ),
            madeUpCase(
                "CA3", status: "seen", kinds: ["limping", "thin"], text: "Keeps off its back leg.", urgency: "today", stay: "back",
                cat: shachor, photos: ["k3a", "k3b"], steps: [("sent", 30), ("seen", 28)], outcome: nil
            ),
            madeUpCase(
                "CA2", status: "going", kinds: ["still"], text: "", urgency: "now", stay: "stay", cat: nil,
                photos: ["k2"], steps: [("sent", 76), ("seen", 75.5), ("going", 75)], outcome: nil
            ),
            madeUpCase(
                "CA1", status: "closed", kinds: ["kitten"], text: "Alone by the bins, crying.", urgency: "now", stay: "stay",
                cat: mitzi, photos: ["k1a", "k1b", "k1c"], steps: [("sent", 200), ("seen", 199), ("going", 198), ("closed", 190)],
                outcome: "vet"
            ),
            unknown,
        ]
    }

    /// One made-up case as `case_view` writes it: its id ends in `tail`,
    /// and each step was reached so many hours before the stand-in's now.
    private func madeUpCase(
        _ tail: String,
        status: String,
        kinds: [String],
        text: String,
        urgency: String,
        stay: String,
        cat: [String: Any]?,
        photos: [String],
        steps: [(String, Double)],
        outcome: String?,
        place: [String: Double]? = nil
    ) -> [String: Any] {
        let at = { (hours: Double) -> String in
            ISO8601DateFormatter().string(from: self.start.addingTimeInterval(-hours * 3600))
        }
        var made: [String: Any] = [:]
        made["caseId"] = "01JC0000000000000000000\(tail)"
        made["sessionId"] = "01JC0000000000000000000S\(tail.suffix(2))"
        made["status"] = status
        made["kinds"] = kinds
        made["text"] = text
        made["urgency"] = urgency
        made["canStay"] = stay
        made["cat"] = cat.map { $0 as Any } ?? NSNull()
        made["photos"] = photos.map { name -> [String: String] in
            ["photoId": name, "thumb": "standin://photo/\(name)", "medium": "standin://photo/\(name)"]
        }
        made["createdAt"] = at(steps.first?.1 ?? 0)
        made["history"] = steps.map { step -> [String: String] in ["status": step.0, "at": at(step.1)] }
        made["outcome"] = outcome.map { $0 as Any } ?? NSNull()
        made["call"] = ["number": StandInBackend.callNumber, "label": StandInBackend.callLabel]
        if let place {
            made["place"] = place
        }
        return made
    }

    /// Recorded as "my cases": those opened in this run, newest first,
    /// then the made-up ones ("-noCases": none of them), each as it is
    /// now: what others did in this run shows here too, as on the server,
    /// which lists them through `case_view`. A case deleted is gone.
    func myCases() async throws -> [CatCase] {
        try await reach()
        try inCircle()
        keep("my cases")
        let mine = everyCase().filter { $0.reporter == StandInBackend.memberId }
        return Read.cases(["cases": mine.map { view($0) }])
    }

    /// As `_get_case`: any case, to every member; `gone` once deleted.
    /// The first member other than the reporter to read a `sent` case
    /// makes it `seen`, as on the server. Recorded as "case page".
    func catCase(id: String) async throws -> CatCase {
        try await reach()
        try inCircle()
        keep("case page")
        guard let found = stored(id) else {
            throw ApiError(status: 404, code: "gone", message: "no such case")
        }
        if found.reporter != StandInBackend.memberId && status(of: found) == "sent" {
            step(id, to: "seen", outcome: nil, by: StandInBackend.memberId)
            keep("case seen \(id.suffix(3))")
        }
        guard let read = Read.catCase(view(found)) else {
            throw ApiError(status: 404, code: "gone", message: "no such case")
        }
        return read
    }

    /// The made-up member's id, as other people's cases name their
    /// reporters by theirs.
    private static let memberId = "u-me"

    /// The cases of other people: one just sent and most urgent, its
    /// reporter First Tester, with its place (in an admin's view); one
    /// seen, whose reporter's account went, sent with no place, which
    /// Second Tester already says is OK; and one closed. Times hang on the
    /// stand-in's clock.
    private var othersCases: [[String: Any]] {
        [
            madeUpCase(
                "CB3", status: "sent", kinds: ["hurt"], text: "By the bike racks, holding up a paw.", urgency: "now", stay: "stay",
                cat: nil, photos: ["b3"], steps: [("sent", 1)], outcome: nil,
                place: ["lat": 31.26187, "lon": 34.80236, "accuracyM": 9]
            ),
            madeUpCase(
                "CB2", status: "seen", kinds: ["eyes", "thin"], text: "", urgency: "today", stay: "back",
                cat: nil, photos: ["b2a", "b2b"], steps: [("sent", 50), ("seen", 49)], outcome: nil
            ),
            madeUpCase(
                "CB1", status: "closed", kinds: ["other"], text: "", urgency: "wait", stay: "no",
                cat: nil, photos: ["b1"], steps: [("sent", 120), ("seen", 110), ("closed", 100)], outcome: "treated",
                place: ["lat": 31.26412, "lon": 34.80388, "accuracyM": 15]
            ),
        ]
    }

    /// Who reported each made-up case of other people, and who made each
    /// later step ("u-gone": an account that went). The member's own
    /// were reported by the member; their later steps by Second Tester.
    private static let othersReporters = ["CB3": "u-a", "CB2": "u-gone", "CB1": "u-c"]
    private static let othersSteppers = ["CB3": "u-b", "CB2": "u-b", "CB1": "u-c"]
    /// Who was going, and who said the cat is OK, before this run: Second
    /// Tester to the member's CA2, and Second Tester says CB2's cat is OK,
    /// so the member's word is the second and closes it.
    private static let goingBefore = ["CA2": ["u-b"]]
    private static let okBefore = ["CB2": ["u-b"]]

    /// The made-up messages, oldest first, by the case's id's end: another
    /// member's and the member's on CA3, another member's on the closed
    /// CA1. Never a phone number or an address.
    private func madeUpMessages(_ tail: String) -> [[String: Any]] {
        let at = { (hours: Double) -> String in
            ISO8601DateFormatter().string(from: self.start.addingTimeInterval(-hours * 3600))
        }
        let line = { (id: String, from: String, name: String?, text: String, hours: Double) -> [String: Any] in
            ["messageId": "01JC00000000000000000000M\(id)", "from": from, "name": name.map { $0 as Any } ?? NSNull(),
             "text": text, "at": at(hours), "mine": from == "reporter"]
        }
        switch tail {
        case "CA3":
            return [
                line("1", "member", "Second Tester", "Seen it. Is it still near the steps?", 27),
                line("2", "reporter", displayName, "Yes, under the bench by the steps.", 26),
            ]
        case "CA1":
            return [line("3", "member", "Second Tester", "Taken to the clinic. Thank you for telling us.", 191)]
        default:
            return []
        }
    }

    /// Every case the stand-in holds, as stored, with its reporter: the
    /// member's (opened in this run, then the made-up ones) and other
    /// people's. The ones deleted in this run are not there. Called
    /// outside the lock.
    private func everyCase() -> [(raw: [String: Any], reporter: String?)] {
        let (made, gone) = lock.withLock { (opened, casesDeleted) }
        let mine = (made + (noCases ? [] : madeUpCases)).map { (raw: $0, reporter: Optional(StandInBackend.memberId)) }
        let others = othersCases.map { raw -> (raw: [String: Any], reporter: String?) in
            let tail = String(((raw["caseId"] as? String) ?? "").suffix(3))
            let who = StandInBackend.othersReporters[tail]
            return (raw: raw, reporter: who == "u-gone" ? nil : who)
        }
        return (mine + others).filter { !gone.contains(($0.raw["caseId"] as? String) ?? "") }
    }

    private func stored(_ id: String) -> (raw: [String: Any], reporter: String?)? {
        everyCase().first { ($0.raw["caseId"] as? String) == id }
    }

    /// A case's status as it is now. Called outside the lock.
    private func status(of found: (raw: [String: Any], reporter: String?)) -> String {
        let id = (found.raw["caseId"] as? String) ?? ""
        return lock.withLock { moved[id]?.status } ?? ((found.raw["status"] as? String) ?? "")
    }

    /// Moves a case on, with a history entry by `by`. Called outside the
    /// lock.
    private func step(_ id: String, to status: String, outcome: String?, by: String) {
        let at = ISO8601DateFormatter().string(from: start)
        lock.withLock {
            let before = moved[id]?.steps ?? []
            moved[id] = (status: status, outcome: outcome, steps: before + [["status": status, "at": at, "byId": by]])
        }
    }

    /// Who is going to a case and who said it is OK, as they are now.
    /// Called outside the lock.
    private func helpers(_ id: String) -> (going: [String], ok: [String]) {
        let tail = String(id.suffix(3))
        return lock.withLock {
            (goingBy[id] ?? StandInBackend.goingBefore[tail] ?? [], okBy[id] ?? StandInBackend.okBefore[tail] ?? [])
        }
    }

    /// Someone as `case_view` names them; nil for an account that went.
    private func named(_ userId: String?) -> [String: Any]? {
        guard let userId else { return nil }
        if userId == StandInBackend.memberId {
            return ["userId": userId, "displayName": displayName]
        }
        guard let friend = StandInBackend.madeUpFriends.first(where: { $0.person.userId == userId }) else { return nil }
        return ["userId": userId, "displayName": friend.person.displayName]
    }

    /// A case as `case_view` writes it now, for every member: what was
    /// done to it in this run, its messages, who is going and who says the
    /// cat is OK, by name, and whether the member reported it. Who
    /// reported it, who made each step, the reporter's false reports and
    /// the place are in an admin's view alone ("-admin"), as on the server
    /// until the next issue opens the place to every member.
    private func view(_ found: (raw: [String: Any], reporter: String?)) -> [String: Any] {
        var made = found.raw
        let id = (made["caseId"] as? String) ?? ""
        let tail = String(id.suffix(3))
        let (change, notes) = lock.withLock { (moved[id], written[id] ?? []) }
        if let change {
            made["status"] = change.status
            made["outcome"] = change.outcome.map { $0 as Any } ?? NSNull()
            made["history"] = ((made["history"] as? [[String: Any]]) ?? []) + change.steps
        }
        let mine = found.reporter == StandInBackend.memberId
        made["messages"] = (madeUpMessages(tail) + notes).map { message -> [String: Any] in
            var shown = message
            // The reporter's carry no name but to an admin.
            if (shown["from"] as? String) == "reporter" && !admin {
                shown["name"] = NSNull()
            }
            return shown
        }
        let (going, ok) = helpers(id)
        made["going"] = going.compactMap { named($0) }
        made["ok"] = ok.compactMap { named($0) }
        made["goingByMe"] = going.contains(StandInBackend.memberId)
        made["okByMe"] = ok.contains(StandInBackend.memberId)
        made["mine"] = mine
        // As `case_view`: `waiting` from the clock while the case is sent,
        // overdue after two hours (`WAIT_FOR_A_PERSON`); CA4, sent three
        // hours before the stand-in's now, is overdue, CB3 not yet.
        if (made["status"] as? String) == "sent" {
            let since = (made["createdAt"] as? String) ?? ""
            let opened = ISO8601DateFormatter().date(from: since) ?? start
            made["waiting"] = ["since": since, "overdue": start.timeIntervalSince(opened) >= 2 * 3600] as [String: Any]
        } else {
            made["waiting"] = NSNull()
        }
        // The place: exact while open, rounded with no accuracy once
        // closed.
        if let place = made["place"] as? [String: Any], (made["status"] as? String) == "closed" {
            let round = { (value: Any?) -> Double in (((value as? NSNumber)?.doubleValue ?? 0) * 1000).rounded() / 1000 }
            made["place"] = ["lat": round(place["lat"]), "lon": round(place["lon"])]
        }
        let stepper = mine ? "u-b" : StandInBackend.othersSteppers[tail]
        let steps = ((made["history"] as? [[String: Any]]) ?? []).enumerated().map { index, step -> [String: Any] in
            var plain = step
            let by = (step["byId"] as? String) ?? (index == 0 ? found.reporter : stepper)
            plain["byId"] = nil
            // Who made a step is an admin's to read.
            let shownBy: Any? = self.admin ? (self.named(by).map { $0 as Any } ?? NSNull()) : nil
            plain["by"] = shownBy
            return plain
        }
        made["history"] = steps
        guard admin else {
            made["place"] = nil
            made["reporter"] = NSNull()
            return made
        }
        made["reporter"] = named(found.reporter).map { shown -> Any in
            var person = shown
            person["avatar"] = NSNull()
            return person
        } ?? NSNull()
        made["falseReports"] = tail == "CB2" ? 1 : 0
        made["place"] = made["place"] ?? NSNull()
        return made
    }

    /// As `_list_cases` with `state=open`, to every member: `now` first,
    /// then `today`, then `wait`, the oldest first within each. Recorded
    /// as "open cases"; "-noOpenCases": none.
    func openCases() async throws -> [CatCase] {
        try await reach()
        try inCircle()
        keep("open cases")
        let shown = everyCase().map { view($0) }.filter { CatCase.steps.dropLast().contains(($0["status"] as? String) ?? "") }
        let rank = { (made: [String: Any]) -> (Int, String) in
            (CatCase.urgencies.firstIndex(of: (made["urgency"] as? String) ?? "") ?? CatCase.urgencies.count,
             (made["createdAt"] as? String) ?? "")
        }
        let ordered = shown.sorted { rank($0) < rank($1) }
        return Read.cases(["cases": noOpenCases ? [] : ordered])
    }

    /// What `going` and `ok` check first, as `_set_going` and `_set_ok`:
    /// the flag, the terms, a case that is there, not the member's own,
    /// and still open (409 `closed` with the case as it is).
    private func helpable(_ caseId: String, as name: String) throws -> (raw: [String: Any], reporter: String?) {
        try inCircle()
        try termsFirst()
        let tail = String(caseId.suffix(3))
        guard let found = stored(caseId) else {
            keep("\(name) \(tail) gone")
            throw ApiError(status: 404, code: "gone", message: "no such case")
        }
        if found.reporter == StandInBackend.memberId {
            keep("\(name) \(tail) own_case")
            throw ApiError(status: 409, code: "own_case", message: "the reporter does not say this")
        }
        if status(of: found) == "closed" {
            keep("\(name) \(tail) closed")
            throw ApiError(status: 409, code: "closed", message: "this case is closed", current: Read.catCase(view(found)))
        }
        return found
    }

    /// As `_set_going` and `_unset_going`: the first "I'm going" moves a
    /// `sent` or `seen` case to `going`; taking it back never moves it
    /// back. Recorded as "case going CB3 on" or "case going CB3 off".
    func going(caseId: String, on: Bool) async throws -> CatCase {
        try await reach()
        let found = try helpable(caseId, as: "case going")
        let tail = String(caseId.suffix(3))
        let now = helpers(caseId).going
        lock.withLock {
            goingBy[caseId] = on ? (now.contains(StandInBackend.memberId) ? now : now + [StandInBackend.memberId]) : now.filter { $0 != StandInBackend.memberId }
        }
        if on && ["sent", "seen"].contains(status(of: found)) {
            step(caseId, to: "going", outcome: nil, by: StandInBackend.memberId)
        }
        keep("case going \(tail) \(on ? "on" : "off")")
        return Read.catCase(view(found))!
    }

    /// As `_set_ok` and `_unset_ok`: one per person; the second different
    /// person's closes the case as `ok`. Recorded as "case ok CB2 on",
    /// "case ok CB2 off", and "case ok CB2 closed" when it closes.
    func catIsOK(caseId: String, on: Bool) async throws -> CatCase {
        try await reach()
        let found = try helpable(caseId, as: "case ok")
        let tail = String(caseId.suffix(3))
        let now = helpers(caseId).ok
        let after = on ? (now.contains(StandInBackend.memberId) ? now : now + [StandInBackend.memberId]) : now.filter { $0 != StandInBackend.memberId }
        lock.withLock {
            okBy[caseId] = after
        }
        keep("case ok \(tail) \(on ? "on" : "off")")
        if after.count >= CatCase.oksToClose {
            step(caseId, to: "closed", outcome: "ok", by: StandInBackend.memberId)
            keep("case ok \(tail) closed")
        }
        return Read.catCase(view(found))!
    }

    /// As `_set_case_status`, admins only since H6 (`admins_only` 403):
    /// the terms first; any open case closed with any outcome; the same
    /// close again answers the case; a closed case closed another way is
    /// `closed` with the case as it is. Recorded as "case status CA4
    /// closed vet".
    func closeCase(id: String, outcome: String) async throws -> CatCase {
        try await reach()
        try inCircle()
        guard admin else {
            throw ApiError(status: 403, code: "admins_only", message: "admins only")
        }
        try termsFirst()
        guard let found = stored(id) else {
            throw ApiError(status: 404, code: "gone", message: "no such case")
        }
        guard CatCase.outcomes.contains(outcome) else {
            throw ApiError(status: 400, code: nil, message: "not an outcome the server takes")
        }
        let tail = String(id.suffix(3))
        let now = view(found)
        if (now["status"] as? String) == "closed" {
            if (now["outcome"] as? String) == outcome {
                keep("case status \(tail) again")
                return Read.catCase(now)!
            }
            keep("case status \(tail) closed already")
            throw ApiError(status: 409, code: "closed", message: "this case is closed", current: Read.catCase(now))
        }
        step(id, to: "closed", outcome: outcome, by: StandInBackend.memberId)
        keep("case status \(tail) closed \(outcome)")
        return Read.catCase(view(found))!
    }

    /// As `_delete_case`: its reporter's alone (`not_yours` 403); the same
    /// call again answers the same. Recorded as "case delete CA4".
    func deleteCase(id: String) async throws {
        try await reach()
        try inCircle()
        let tail = String(id.suffix(3))
        if lock.withLock({ casesDeleted.contains(id) }) {
            keep("case delete \(tail) again")
            return
        }
        guard let found = stored(id) else {
            throw ApiError(status: 404, code: "gone", message: "no such case")
        }
        guard found.reporter == StandInBackend.memberId else {
            throw ApiError(status: 403, code: "not_yours", message: "only its reporter deletes a case")
        }
        lock.withLock {
            _ = casesDeleted.insert(id)
        }
        keep("case delete \(tail)")
    }

    /// As `_post_case_message`: every member; the terms first; the same id
    /// again answers the first message; `closed` on a closed case; thirty a
    /// day per case. Recorded as "case message CA3 from reporter": never
    /// the words.
    func sendCaseMessage(caseId: String, messageId: String, text: String) async throws -> CatCase.Message {
        try await reach()
        try inCircle()
        guard let found = stored(caseId) else {
            throw ApiError(status: 404, code: "gone", message: "no such case")
        }
        try termsFirst()
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ScanFlow.isUlid(messageId), !words.isEmpty, ScanFlow.length(words) <= CatCase.messageLimit else {
            throw ApiError(status: 400, code: nil, message: "not a message the server takes")
        }
        let tail = String(caseId.suffix(3))
        if let again = lock.withLock({ (written[caseId] ?? []).first { ($0["messageId"] as? String) == messageId } }) {
            keep("case message \(tail) again")
            return Read.caseMessage(again)!
        }
        if status(of: found) == "closed" {
            keep("case message \(tail) closed")
            throw ApiError(status: 409, code: "closed", message: "this case is closed")
        }
        if lock.withLock({ (written[caseId] ?? []).count >= 30 }) {
            keep("case message \(tail) rate_limited")
            throw ApiError(status: 429, code: "rate_limited", message: "Too many of these for now. Try again later.")
        }
        let from = found.reporter == StandInBackend.memberId ? "reporter" : "member"
        let message: [String: Any] = [
            "messageId": messageId, "from": from, "name": displayName, "text": words,
            "at": ISO8601DateFormatter().string(from: start), "mine": true,
        ]
        lock.withLock {
            written[caseId, default: []].append(message)
        }
        keep("case message \(tail) from \(from)")
        return Read.caseMessage(message)!
    }

    /// Recorded as "achievements", or "achievements 503" under
    /// "-achievementsFail", where every call fails as a server that is
    /// down does.
    /// Kept as it is asked, before the moment it takes: the failure's walk
    /// reads App info straight after Try again.
    func achievements() async throws -> Achievements {
        keep(achievementsFail ? "achievements 503" : "achievements")
        try await reach()
        if achievementsFail {
            throw ApiError(status: 503, code: nil, message: "The request failed (503).")
        }
        return Read.achievements(StandInBackend.madeUpAchievements)
    }

    /// One option of a made-up poll. `order` stands for when it was
    /// suggested: the earlier wins a tie, as on the server.
    private struct Option {
        let key: String
        let name: String
        var votes: Int
        /// The member's own suggestion, not checked yet.
        var pending: Bool
        let order: Int
    }

    /// Mitzi's poll: her name leading, a second name behind it, and the
    /// member's own suggestion still being checked, which they voted for
    /// and have since taken the vote off. Shachor's: the admins' name in
    /// the lead, and two names friends chose (`friendVotes`), which the
    /// feed's vote card is about. The cat with no name: no option yet.
    private static let madeUpPolls: [String: [Option]] = [
        "c1": [
            Option(key: "mitzi", name: "Mitzi", votes: 5, pending: false, order: 0),
            Option(key: "pilpel", name: "Pilpel", votes: 2, pending: false, order: 1),
            Option(key: "ptitim", name: "Ptitim", votes: 0, pending: true, order: 2),
        ],
        "c2": [
            Option(key: "shachor", name: "Shachor", votes: 4, pending: false, order: 0),
            Option(key: "laila", name: "Laila", votes: 3, pending: false, order: 1),
            Option(key: "kafe", name: "Kafe", votes: 1, pending: false, order: 2),
        ],
        "c3": [],
    ]

    /// The friends' votes on Shachor's name, newest first: three on Laila,
    /// the newest of all First Tester's, and one on Kafe. The other votes
    /// are strangers'.
    private static let friendVotes: [(userId: String, key: String)] = [
        ("u-a", "laila"), ("u-b", "laila"), ("u-d", "kafe"), ("u-c", "laila"),
    ]

    /// The feed's card of friends' votes on Shachor's name, as `_vote_card`
    /// builds it: from the poll as it is now, with the friends who chose
    /// each name; none when no friend's vote is left (removed or blocked).
    /// Called under the lock.
    private func voteCard() -> NameVote? {
        let theirs = StandInBackend.friendVotes.filter { friendIds.contains($0.userId) && !blocked.contains($0.userId) }
        guard let newest = theirs.first else { return nil }
        let people = Dictionary(uniqueKeysWithValues: StandInBackend.everyone.map { ($0.person.userId, $0.person) })
        let poll = pollView("c2")
        var friends: [String: [Person]] = [:]
        for vote in theirs {
            if let person = people[vote.userId] {
                friends[vote.key, default: []].append(person)
            }
        }
        guard let chosen = poll.options.first(where: { $0.nameKey == newest.key }) else { return nil }
        let voters = friends[chosen.nameKey] ?? []
        return NameVote(
            id: "vote-c2",
            createdAt: start.addingTimeInterval(-5 * 3600),
            catId: "c2",
            catName: poll.name,
            cover: URL(string: "standin://photo/cat-shachor"),
            name: chosen.name,
            voters: voters,
            friendsVoted: theirs.count,
            poll: poll,
            friends: friends
        )
    }

    /// The poll as `_names_view` answers it. Called under the lock.
    private func pollView(_ catId: String) -> Poll {
        let options = polls[catId] ?? []
        let mine = votes[catId]
        let live = options.filter { !$0.pending }.sorted { ($0.votes, -$0.order) > ($1.votes, -$1.order) }
        let leader = live.first { $0.votes > 0 }
        let shown = { (option: Option) in
            Poll.Option(
                nameKey: option.key, name: option.name, votes: option.votes,
                leading: option.key == leader?.key, mine: option.key == mine, pending: option.pending
            )
        }
        let admins = StandInBackend.campus.first { $0.id == catId }?.name
        return Poll(
            name: leader?.name ?? admins,
            nameSource: leader != nil ? "poll" : admins != nil ? "admin" : "none",
            options: live.map(shown) + options.filter(\.pending).map(shown),
            total: live.reduce(0) { $0 + $1.votes },
            locked: nil
        )
    }

    /// The member's vote moved to `key` (nil: taken back), as `_move_vote`.
    /// Called under the lock.
    private func move(_ catId: String, to key: String?) {
        let old = votes[catId]
        guard old != key, var options = polls[catId] else { return }
        for index in options.indices {
            if options[index].key == old {
                options[index].votes -= 1
            }
            if options[index].key == key {
                options[index].votes += 1
            }
        }
        polls[catId] = options
        votes[catId] = key
    }

    /// What `require_terms` refuses, refused here too.
    private func termsFirst() throws {
        if !accepted {
            stale = false
            throw ApiError(status: 403, code: "terms_required", message: "accept the terms first")
        }
    }

    func names(catId: String) async throws -> Poll {
        try await reach()
        return lock.withLock { pollView(catId) }
    }

    /// Recorded as "suggest Name, new" or "suggest Name, merged into key":
    /// the name as typed, so the test knows it went as written. Only the
    /// made-up server's record holds it, never the trail.
    func suggest(catId: String, name: String) async throws -> Poll {
        try await reach()
        try termsFirst()
        let cleaned = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !cleaned.isEmpty, ScanFlow.length(cleaned) <= ScanFlow.nameLimit else {
            keep("suggest refused")
            throw ApiError(status: 400, code: nil, message: "name is longer than 24 characters")
        }
        let key = cleaned.lowercased()
        return lock.withLock { () -> Poll in
            guard polls[catId] != nil else { return pollView(catId) }
            if polls[catId]?.contains(where: { $0.key == key }) == true {
                kept.append("suggest \(cleaned), merged into \(key)")
            } else {
                let order = polls[catId]?.count ?? 0
                polls[catId]?.append(Option(key: key, name: cleaned, votes: 0, pending: true, order: order))
                kept.append("suggest \(cleaned), new")
            }
            move(catId, to: key)
            return pollView(catId)
        }
    }

    /// Recorded as "vote key" for a first vote and "vote key from old" for
    /// a vote moved.
    func vote(catId: String, nameKey: String) async throws -> Poll {
        try await reach()
        try termsFirst()
        return try lock.withLock { () -> Poll in
            guard polls[catId]?.contains(where: { $0.key == nameKey }) == true else {
                kept.append("vote gone")
                throw ApiError(status: 404, code: "gone", message: "no such name in this poll")
            }
            let old = votes[catId]
            if old != nameKey {
                kept.append(old.map { "vote \(nameKey) from \($0)" } ?? "vote \(nameKey)")
            }
            move(catId, to: nameKey)
            return pollView(catId)
        }
    }

    /// Recorded as "unvote key". Asks no terms, as the API.
    func unvote(catId: String) async throws -> Poll {
        try await reach()
        return lock.withLock { () -> Poll in
            if let old = votes[catId] {
                kept.append("unvote \(old)")
            }
            move(catId, to: nil)
            return pollView(catId)
        }
    }

    /// The campus with its dates, which hang on the stand-in's clock.
    private var dated: [Cat] {
        let logged = lock.withLock { fed }
        return StandInBackend.campus.map { cat in
            var cat = cat
            switch cat.id {
            case "c1":
                cat.lastSeenAt = start.addingTimeInterval(-2 * 3600)
                cat.firstSeenAt = start.addingTimeInterval(-40 * 86400)
                cat.lastFedAt = start.addingTimeInterval(-3 * 3600)
            case "c2":
                cat.lastSeenAt = start.addingTimeInterval(-3 * 86400)
                cat.firstSeenAt = start.addingTimeInterval(-90 * 86400)
                // The member fed Shachor a short while ago: another log is
                // `too_soon`.
                cat.lastFedAt = start.addingTimeInterval(-1 * 3600)
            default:
                // Never seen since it was added: no "last seen" is sent,
                // and nobody has fed it: no "last fed".
                cat.firstSeenAt = start.addingTimeInterval(-5 * 86400)
            }
            if let now = logged[cat.id] {
                cat.lastFedAt = now
            }
            if feedingOff {
                // As `_cat_card` with the flag off: the server sends none.
                cat.lastFedAt = nil
            }
            return cat
        }
    }

    /// One line per capture call, in the order they came: "encounter
    /// place", "media 1 camera place", "upload 1", "complete 1", "pick c2
    /// shown c2 ranked 0", "proposal 1 name coat tabby region library
    /// traits friendly", "post not_ready", "post claim c2 photos 1 2 text
    /// region", "post proposal 1 photos 3 text region". A name idea is
    /// recorded as "name" or "no-name", never itself.
    var record: [String] {
        lock.lock()
        defer { lock.unlock() }
        return kept
    }

    private func keep(_ line: String) {
        lock.lock()
        defer { lock.unlock() }
        kept.append(line)
    }

    private func number(_ photoId: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        if let known = numbers[photoId] {
            return known
        }
        numbers[photoId] = numbers.count + 1
        return numbers.count
    }

    private func reach() async throws {
        // A moment, as a phone's link takes, so the screen shows progress.
        try? await Task.sleep(for: .milliseconds(150))
        if offline {
            throw ApiError(status: 0, code: "no connection", message: "The server could not be reached. Check the connection and try again.")
        }
    }

    func createEncounter(id: String, place: Fix?) async throws -> Int {
        try await reach()
        keep("encounter \(place == nil ? "no-place" : "place")")
        return 200
    }

    func startPhoto(_ photo: PhotoStart) async throws -> Started {
        try await reach()
        let body = photo.body
        let placed = body["lat"] != nil || body["lon"] != nil
        keep("media \(number(photo.photoId)) \((body["origin"] as? String) ?? "none") \(placed ? "place" : "no-place")")
        return Started(status: 200, target: Presigned(url: URL(string: "standin://storage/\(photo.photoId)")!, fields: [:]))
    }

    func upload(_ file: URL, to target: Presigned, progress: @escaping @Sendable (Double) -> Void) async throws -> Stored {
        try await reach()
        let photo = number(target.url.lastPathComponent)
        if failsOnce && photo == 2 {
            let first = lock.withLock { () -> Bool in
                defer { failed = true }
                return !failed
            }
            if first {
                progress(0.4)
                try? await Task.sleep(for: .milliseconds(300))
                keep("upload \(photo) timed out")
                throw ApiError(status: 0, code: "timed out", message: "The upload did not reach storage.")
            }
        }
        guard FileManager.default.fileExists(atPath: file.path) else {
            throw ApiError(status: 0, code: "no file", message: "The photo is not on the phone.")
        }
        for step in 1...4 {
            progress(Double(step) / 4)
            try? await Task.sleep(for: .milliseconds(80))
        }
        keep("upload \(photo)")
        return Stored(status: 204, bytes: (try? Data(contentsOf: file).count) ?? 0, smaller: false)
    }

    func complete(photoId: String) async throws -> Int {
        try await reach()
        keep("complete \(number(photoId))")
        return 200
    }

    /// Recorded as "pick c2 shown c2 ranked 0" (no model) or "pick new
    /// shown c2,c1,c3 ranked 3 by standin-1": the made-up cats' ids, never
    /// a photo's.
    func pick(encounterId: String, _ pick: PickBody) async throws -> Int {
        try await reach()
        let body = pick.body
        // What `_record_pick` refuses, refused here too.
        let choice = body["choice"] as? String ?? ""
        let shown = body["shown"] as? [String] ?? []
        let ranked = body["ranked"] as? [[String: Any]]
        let model = body["modelVersion"] as? String ?? ""
        let known = { (catId: String?) in StandInBackend.campus.contains { $0.id == catId } }
        guard ["cat", "none", "unsure", "new"].contains(choice),
              (1...5).contains(shown.count), shown.allSatisfy({ known($0) }),
              let ranked, ranked.count <= Guess.keep,
              ranked.allSatisfy({ known($0["catId"] as? String) && (-1.0...1.0).contains($0["score"] as? Double ?? 9) }),
              Guess.isVersion(model),
              choice == "cat" ? known(pick.catId) : pick.catId == nil
        else {
            keep("pick refused")
            throw ApiError(status: 400, code: nil, message: "shown must list 1 to 5 cat ids")
        }
        let what = choice == "cat" ? pick.catId ?? "" : choice
        let by = model == PickBody.noModel ? "" : " by \(model)"
        keep("pick \(what) shown \(shown.joined(separator: ",")) ranked \(ranked.count)\(by)")
        return 200
    }

    /// The made-up campus's shared vectors, made against `StandInEngine`:
    /// Shachor first, then Mitzi, met twice, then the cat with no name.
    /// Read, not recorded: every Scan reads them.
    func vectors(version: String, after: String?) async throws -> VectorPage {
        try await reach()
        guard version == StandInEngine.name else {
            return VectorPage(templates: [], next: nil)
        }
        let made = [("c2", Float(0.62), "s1"), ("c1", Float(0.48), "s2"), ("c1", Float(0.3), "s3"), ("c3", Float(0.41), "s4")]
        let templates = made.enumerated().map { index, entry in
            Template(
                photoId: "p\(index + 1)",
                catId: entry.0,
                sessionId: entry.2,
                vector: StandInEngine.vector(score: entry.1, axis: index + 2)
            )
        }
        return VectorPage(templates: templates, next: nil)
    }

    /// The made-up member is no admin: never asked.
    func gallery() async throws -> [GalleryPhoto] {
        try await reach()
        keep("gallery")
        return []
    }

    func shareVectors(version: String, _ vectors: [SharedVector]) async throws -> Int {
        try await reach()
        keep("share \(vectors.count)")
        return vectors.count
    }

    func propose(_ proposal: ProposalBody) async throws -> Int {
        try await reach()
        // What `_create_proposal` refuses, refused here too.
        let coatKnown = proposal.coat.map { coat in Campus.coats.contains { $0.id == coat } } ?? true
        let placeKnown = proposal.regionId.map { region in region == Campus.elsewhere.id || Campus.places.contains { $0.id == region } } ?? true
        let traitsKnown = proposal.traits.allSatisfy { trait in Campus.traits.contains { $0.id == trait } }
        guard ScanFlow.isUlid(proposal.proposalId), coatKnown, placeKnown, traitsKnown,
              (proposal.nameIdea ?? "").unicodeScalars.count <= ScanFlow.nameLimit,
              ScanFlow.length(proposal.about ?? "") <= ScanFlow.aboutLimit
        else {
            keep("proposal refused")
            throw ApiError(status: 400, code: nil, message: "the new cat's answers are not ones the server takes")
        }
        let taken = lock.withLock { () -> Bool in
            proposals[proposal.proposalId] == nil && proposals.values.contains { $0.sessionId == proposal.sessionId }
        }
        if taken {
            keep("proposal already_proposed")
            throw ApiError(status: 409, code: "already_proposed", message: "this encounter has a proposal already")
        }
        let number = lock.withLock { () -> Int in
            if let known = proposals[proposal.proposalId] {
                return known.number
            }
            let made = proposals.count + 1
            proposals[proposal.proposalId] = (made, proposal.sessionId)
            proposed.insert([
                "proposalId": proposal.proposalId,
                "sessionId": proposal.sessionId,
                "nameIdea": proposal.nameIdea ?? "",
                "coat": proposal.coat.map { $0 as Any } ?? NSNull(),
                "regionId": proposal.regionId.map { $0 as Any } ?? NSNull(),
                "traits": proposal.traits,
                "about": proposal.about ?? "",
                "status": "open",
                "catId": NSNull(),
                "createdAt": ISO8601DateFormatter().string(from: start),
            ], at: 0)
            return made
        }
        let name = (proposal.nameIdea ?? "").isEmpty ? "no-name" : "name"
        let traits = proposal.traits.isEmpty ? "none" : proposal.traits.joined(separator: ",")
        // "about" only when said, so a record without one reads as before.
        let about = proposal.about == nil ? "" : " about"
        keep("proposal \(number) \(name) coat \(proposal.coat ?? "none") region \(proposal.regionId ?? "none") traits \(traits)\(about)")
        return 200
    }

    func post(_ post: PostBody) async throws -> Int {
        try await reach()
        var named: Int?
        if let proposalId = post.proposalId, post.catId == nil {
            // As `_claimed_proposal`: the post names a proposal the server has.
            named = lock.withLock { proposals[proposalId].flatMap { $0.sessionId == post.sessionId ? $0.number : nil } }
            if named == nil {
                keep("post refused, no such proposal")
                throw ApiError(status: 400, code: nil, message: "no such proposal for this encounter")
            }
        }
        let first = lock.withLock { () -> Bool in
            defer { answeredNotReady = true }
            return notReadyOnce && !answeredNotReady
        }
        if first {
            keep("post not_ready")
            throw ApiError(status: 425, code: "not_ready", message: "a photo is still uploading")
        }
        let photos = post.photoIds.map { "\(number($0))" }.joined(separator: " ")
        let words = (post.text ?? "").isEmpty ? "no-text" : "text"
        let claim = post.catId.map { "claim \($0)" } ?? named.map { "proposal \($0)" } ?? "no-claim"
        keep("post \(claim) photos \(photos) \(words) \(post.shareRegion ? "region" : "no-region")")
        let cat = StandInBackend.campus.first { $0.id == post.catId }
        let made = Post(
            id: post.postId,
            author: Person(userId: "u-test", username: "test.member", displayName: "Test Member", avatar: nil),
            catName: cat?.name,
            photos: post.photoIds.map { Photo(id: $0, thumb: URL(string: "standin://photo/\($0)"), medium: URL(string: "standin://photo/\($0)")) },
            text: post.text ?? "",
            likes: 0,
            liked: false,
            createdAt: start,
            mine: true,
            // The author sees their own post while it is being checked.
            state: "pending",
            catId: cat?.id
        )
        lock.withLock {
            if !posted.contains(where: { $0.id == made.id }) {
                posted.insert(made, at: 0)
            }
        }
        return 201
    }

    func cats() async throws -> [Cat] {
        StandInBackend.campus
    }

    func catList() async throws -> CatList {
        try await reach()
        return CatList(cats: dated, catOfTheDay: "c2")
    }

    func cat(id: String) async throws -> CatDetail {
        try await reach()
        guard let cat = dated.first(where: { $0.id == id }) else {
            throw ApiError(status: 404, code: "gone", message: "no such cat")
        }
        let photos = (1...3).map { index in
            let url = URL(string: "standin://photo/\(id)-\(index)")
            return Photo(id: "\(id)-\(index)", thumb: url, medium: url)
        }
        switch id {
        case "c1":
            let day = { (back: Double) in self.start.addingTimeInterval(-back * 86400) }
            return CatDetail(
                cat: cat,
                bio: "Sleeps on the library steps most afternoons. Likes a chin scratch, not a lap.",
                met: Met(encounters: 2, days: 2, firstDay: day(20), lastDay: day(1)),
                photos: photos
            )
        case "c2":
            return CatDetail(cat: cat, bio: "The black cat of the engineering building.", met: nil, photos: photos)
        default:
            return CatDetail(cat: cat, bio: nil, met: nil, photos: Array(photos.prefix(1)))
        }
    }

    /// Recorded as "feeding c1 at library-steps" or "feeding c1": the
    /// made-up cat's id and the spot's, never a name. As `_feed`: 404 with
    /// the flag off, the terms first, Shachor `too_soon` (the member fed him
    /// a short while ago), and the cat's "last fed" now.
    func logFeeding(catId: String, _ feeding: FeedingBody) async throws -> Date? {
        try await reach()
        if feedingOff {
            throw ApiError(status: 404, code: nil, message: "not found")
        }
        try termsFirst()
        keep("feeding \(catId)" + (feeding.spotId.map { " at \($0)" } ?? ""))
        if let spot = feeding.spotId, !Campus.feedingSpots.contains(where: { $0.id == spot }) {
            throw ApiError(status: 400, code: nil, message: "spotId is not a feeding spot")
        }
        if catId == "c2" {
            throw ApiError(status: 429, code: "too_soon", message: "You logged a feeding for this cat a short while ago.")
        }
        lock.withLock { fed[catId] = start }
        return start
    }

    func catPosts(id: String, cursor: String?) async throws -> FeedPage {
        try await reach()
        guard let name = StandInBackend.campus.first(where: { $0.id == id })?.name else {
            return FeedPage(posts: [], cursor: nil)
        }
        let (made, apart) = lock.withLock { (posted, blocked) }
        let shown = (made + madeUp).filter { $0.catName == name && !deleted.contains($0.id) && !apart.contains($0.author.userId) }
        return FeedPage(posts: shown, cursor: nil)
    }

    /// As `GET /me/cats`: the member met Mitzi twice, as her page says;
    /// Shachor and the cat with no name are still to be met, so the
    /// collection shows a slot of each kind.
    func meCats() async throws -> [String: Met] {
        try await reach()
        let day = { (back: Double) in self.start.addingTimeInterval(-back * 86400) }
        return ["c1": Met(encounters: 2, days: 2, firstDay: day(20), lastDay: day(1))]
    }

    func me() async throws -> Me {
        lock.withLock {
            Me(
                userId: "u-test",
                username: username,
                displayName: displayName,
                avatar: avatar.map { URL(string: "standin://photo/avatar-\($0)")! },
                role: admin ? "admin" : "user",
                catsMet: 7,
                encounters: 12,
                termsRequired: !accepted && !stale,
                termsCurrent: "draft",
                namePending: namePending,
                avatarPending: avatarPending,
                inviteCode: StandInBackend.ownCode,
                achievements: true,
                feeding: !feedingOff,
                casesOpen: !casesOff,
                caseAlerts: !casesOff && caseAlerts,
                mayOpenCase: !casesOff
            )
        }
    }

    /// As `PATCH /me` `{caseAlerts}`: ignored like any unknown key with
    /// the flag off (alone, 400). Recorded as "case alerts on" or "case
    /// alerts off".
    func setCaseAlerts(_ on: Bool) async throws -> Me {
        try await reach()
        if casesOff {
            throw ApiError(status: 400, code: nil, message: "nothing to change")
        }
        lock.withLock { caseAlerts = on }
        keep("case alerts \(on ? "on" : "off")")
        return try await me()
    }

    /// Recorded as "rename": the name itself only in the account. As the
    /// server, a new name is the member's at once and pending for others.
    func rename(_ displayName: String) async throws -> Me {
        try await reach()
        try termsFirst()
        let name = displayName.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !name.isEmpty, name.unicodeScalars.count <= 30 else {
            keep("rename refused")
            throw ApiError(status: 400, code: nil, message: "displayName is 1 to 30 characters")
        }
        lock.withLock {
            if name != self.displayName {
                kept.append("rename")
                self.displayName = name
                namePending = true
            }
        }
        return try await me()
    }

    /// The other made-up members' usernames are taken, as on the server.
    /// Recorded as "username ok", "username name_taken" or "username
    /// bad_username", never the name.
    func chooseUsername(_ username: String) async throws -> Me {
        try await reach()
        try termsFirst()
        let name = username.trimmingCharacters(in: .whitespaces).lowercased()
        let rule = #"^[a-z0-9](?:[a-z0-9]|[._](?=[a-z0-9])){1,18}[a-z0-9]$"#
        guard name.range(of: rule, options: .regularExpression) != nil else {
            keep("username bad_username")
            throw ApiError(status: 400, code: "bad_username", message: "a username is 3 to 20 letters a-z, digits, dots or underscores")
        }
        if ["first.tester", "second.tester", "admin"].contains(name) {
            keep("username name_taken")
            throw ApiError(status: 409, code: "name_taken", message: "that username is taken")
        }
        lock.withLock {
            kept.append("username ok")
            self.username = name
        }
        return try await me()
    }

    /// The member's posts as `_my_posts` answers them: the one being
    /// checked from the feed (until it is deleted), the posts made in this
    /// run, and an older public one the feed's page does not reach.
    func myPosts() async throws -> FeedPage {
        try await reach()
        let made = lock.withLock { posted }
        let old = Post(
            id: "p4",
            author: Person(userId: "u-test", username: "test.member", displayName: "Test Member", avatar: nil),
            catName: "Shachor",
            photos: [Photo(id: "d1", thumb: URL(string: "standin://photo/d1"), medium: URL(string: "standin://photo/d1"))],
            text: "Found him by the engineering doors.",
            likes: 5,
            liked: false,
            createdAt: start.addingTimeInterval(-9 * 86400),
            mine: true,
            state: "visible",
            region: "engineering"
        )
        let own = (made + madeUp.filter(\.mine) + [old]).filter { !deleted.contains($0.id) }
        return FeedPage(posts: own, cursor: nil)
    }

    /// Recorded as "delete me confirm <what was sent>", so a test sees the
    /// body went as the server takes it, and how many times.
    func deleteAccount(confirm: String) async throws -> Bool {
        try await reach()
        keep("delete me confirm \(confirm)")
        guard confirm == "delete" else {
            throw ApiError(status: 400, code: "confirm", message: "confirm is \"delete\"")
        }
        return true
    }

    /// Recorded as "avatar start 1". Needs the terms, as the API.
    func startAvatar() async throws -> AvatarStart {
        try await reach()
        try termsFirst()
        let id = Ulid.make()
        let number = lock.withLock { () -> Int in
            let made = avatars.count + 1
            avatars[id] = made
            kept.append("avatar start \(made)")
            return made
        }
        return AvatarStart(avatarId: id, target: Presigned(url: URL(string: "standin://storage/avatar-\(number)")!, fields: [:]))
    }

    /// Recorded as what storage was sent, read from the bytes themselves:
    /// "avatar upload 1 jpeg 143201 bytes 512x512 metadata none". A file
    /// over 200 KB is refused, as the presigned POST's size range.
    func uploadAvatar(_ jpeg: Data, to target: Presigned) async throws -> Int {
        try await reach()
        let number = Int(target.url.lastPathComponent.split(separator: "-").last ?? "") ?? 0
        let kind = jpeg.starts(with: [0xFF, 0xD8, 0xFF]) ? "jpeg" : "not-jpeg"
        let size = Avatar.pixels(jpeg).map { "\($0.width)x\($0.height)" } ?? "unreadable"
        let metadata = Avatar.problem(jpeg) == nil ? "none" : "found"
        keep("avatar upload \(number) \(kind) \(jpeg.count) bytes \(size) metadata \(metadata)")
        guard jpeg.count <= Avatar.maxBytes else {
            throw ApiError(status: 400, code: "storage", message: "Storage refused the photo (400).")
        }
        lock.withLock { avatarBytes[number] = jpeg }
        return 204
    }

    /// Recorded as "avatar complete 1", or "avatar complete 2 bad_photo".
    /// As `_complete_avatar`: refused if the bytes are not a JPEG or still
    /// carry metadata. And the second picture of a launch is refused all
    /// the same, so a walk sees a refusal.
    func completeAvatar(avatarId: String) async throws -> Me {
        try await reach()
        let (number, bytes) = lock.withLock { () -> (Int, Data?) in
            let number = avatars[avatarId] ?? 0
            return (number, avatarBytes[number])
        }
        guard let bytes else {
            keep("avatar complete \(number) try_again")
            throw ApiError(status: 409, code: "try_again", message: "the photo has not reached storage yet")
        }
        if number == 2 || Avatar.problem(bytes) != nil {
            keep("avatar complete \(number) bad_photo")
            throw ApiError(status: 400, code: "bad_photo", message: "this photo cannot be a profile photo: it still carries EXIF or XMP data")
        }
        lock.withLock {
            kept.append("avatar complete \(number)")
            avatar = number
            avatarPending = true
        }
        return try await me()
    }

    /// Recorded as "avatar remove". Asks no terms, as the API.
    func removeAvatar() async throws -> Me {
        try await reach()
        lock.withLock {
            kept.append("avatar remove")
            avatar = nil
            avatarPending = false
        }
        return try await me()
    }

    /// The posts made, the made-up ones, and friends' votes on Shachor's
    /// name among them by time, as the server mixes them.
    func feed(cursor: String?) async throws -> FeedPage {
        let (made, apart, vote) = lock.withLock { (posted, blocked, voteCard()) }
        let posts = (made + madeUp).filter { !deleted.contains($0.id) && !apart.contains($0.author.userId) }
        var cards = posts.map(FeedCard.post)
        if let vote, let at = vote.createdAt {
            let place = cards.firstIndex { ($0.post?.createdAt ?? .distantFuture) < at } ?? cards.count
            cards.insert(.vote(vote), at: place)
        }
        return FeedPage(cards: cards, cursor: nil)
    }

    /// The three made-up posts, as the member's likes left them.
    private var madeUp: [Post] {
        func photo(_ name: String) -> Photo {
            let url = URL(string: "standin://photo/\(name)")
            return Photo(id: name, thumb: url, medium: url)
        }
        func person(_ id: String, _ name: String, _ username: String) -> Person {
            Person(userId: id, username: username, displayName: name, avatar: nil)
        }
        return [
            Post(
                id: "p1",
                author: person("u-a", "First Tester", "first.tester"),
                catName: "Mitzi",
                photos: [photo("a1"), photo("a2")],
                text: "By the library steps again, asleep in the sun.",
                likes: 3,
                liked: liked.contains("p1"),
                createdAt: start.addingTimeInterval(-2 * 3600),
                mine: false,
                state: nil,
                region: "library",
                catId: "c1"
            ),
            Post(
                id: "p2",
                author: person("u-test", "Test Member", "test.member"),
                catName: nil,
                photos: [photo("b1")],
                text: "",
                likes: 0,
                liked: liked.contains("p2"),
                createdAt: start.addingTimeInterval(-26 * 3600),
                mine: true,
                state: "pending"
            ),
            Post(
                id: "p3",
                author: person("u-b", "Second Tester", "second.tester"),
                catName: "Shachor",
                photos: [photo("c1")],
                text: "Let me close enough for one photo.",
                likes: 11,
                liked: true,
                createdAt: start.addingTimeInterval(-3 * 86400),
                mine: false,
                state: nil,
                // An id this app does not know: the card shows no place.
                region: "old-quad",
                catId: "c2"
            ),
        ]
    }

    func like(postId: String, on: Bool) async throws -> Int {
        if ends {
            // What LiveBackend does with a 401.
            gate.ended()
            throw ApiError(status: 401, code: "signed_out", message: "Your sign-in ended. Sign in again.")
        }
        if on && !accepted {
            // What the API does (`require_terms`); the account read next
            // says so.
            stale = false
            throw ApiError(status: 403, code: "terms_required", message: "accept the terms first")
        }
        if on {
            liked.insert(postId)
        } else {
            liked.remove(postId)
        }
        return postId == "p1" ? (on ? 4 : 3) : (on ? 1 : 0)
    }

    func acceptTerms(version: String) async throws -> Me {
        guard version == "draft" else {
            throw ApiError(status: 409, code: "stale_terms", message: "these are not the current terms")
        }
        accepted = true
        return try await me()
    }

    func deletePost(postId: String) async throws {
        // As the API: only the author may.
        guard postId == "p2" || postId == "p4" else {
            throw ApiError(status: 403, code: "not_yours", message: "This is not your post.")
        }
        deleted.insert(postId)
    }

    /// Recorded as "report user u-a harassment", or "report post spam":
    /// a post's id stays out, as App info is held to name no post.
    func report(_ report: Report) async throws {
        reports.append(report)
        if report.targetType == "user" {
            keep("report user \(report.targetId) \(report.reason.rawValue)")
        } else {
            keep("report \(report.targetType) \(report.reason.rawValue)")
        }
    }
}
