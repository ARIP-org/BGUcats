import Foundation

/// What the member API answers with (docs/app-plan/04-api.md), as the
/// screens use it. Read by hand from the JSON, field by field, so one
/// field a server adds or leaves out never empties a whole screen.

struct Me: Equatable {
    let userId: String
    let username: String?
    let displayName: String
    let avatar: URL?
    let role: String
    let catsMet: Int
    let encounters: Int
    /// The terms are not accepted yet: every write will be refused.
    let termsRequired: Bool
    /// The version of the terms in force (`terms.current`): what accepting
    /// them sends.
    let termsCurrent: String?
    /// A new display name is waiting to be checked: its owner sees it
    /// already (`displayName`), everyone else once it has been.
    var namePending: Bool = false
    /// The same for a new profile photo: `avatar` is already the new one
    /// for its owner, everyone else sees it once it has been checked.
    var avatarPending: Bool = false
    /// The code of the member's invite link (`GET /me`'s `inviteCode`, the
    /// same as `GET /me/invite`): the link is built on the phone from it.
    var inviteCode: String? = nil
    /// The account's `achievements` flag (`GET /me`'s `flags`): Profile
    /// has its Achievements row only while it is on, as the web app's card.
    var achievements: Bool = false
    /// The account's `feeding` flag (`GET /me`'s `flags`): a cat's page
    /// has "I fed this cat" only while it is on, as the web app's card.
    var feeding: Bool = false
    /// The account has cases for every member (`GET /me`'s `cases.open`,
    /// the `cases` flag; H7, docs/app-plan/09-cases.md): Help needed, its
    /// red dot, My cases and the volunteers' switch. False, the app shows
    /// nothing of cases. `cases.responder` decides nothing here.
    var casesOpen: Bool = false
    /// The member turned on "Tell me about cats that need help"
    /// (`cases.alerts`, CA13): a volunteer.
    var caseAlerts: Bool = false
    /// May open a case now (`GET /me`'s `cases.member`): the flag is on
    /// and the member's cases are not stopped for false reports (CA8).
    /// The ways to open one ("Report emergency", the line after an
    /// encounter, Scan's case mode) follow it, so a stopped member is
    /// never sent to take photos for a case the server refuses; they
    /// still read and help with every case.
    var mayOpenCase: Bool = false

    /// An admin closes a case alone, with any outcome (CA12).
    var isAdmin: Bool {
        role == "admin"
    }
}

/// `GET /cases/info`: whether a case can be opened now, and the number to
/// call when it is an emergency with who answers it (CA4). Ready only with
/// a number: the form offers nothing to send without one.
struct CaseInfo: Equatable {
    let ready: Bool
    let number: String?
    let label: String?
}

/// A case for a cat that is hurt or sick, as every member reads it
/// (`case_view` in src/app/handler.py; docs/app-plan/04-api.md, "Cases").
/// Read field by field: one the server left out is empty or nil here, and
/// the page is drawn with what there is.
struct CatCase: Equatable, Identifiable {
    /// One step of where the case is, and when it was reached. Who made
    /// it only in an admin's view (`by`).
    struct Step: Equatable {
        let status: String
        let at: Date?
        /// The name of who made the change, in an admin's view; nil to
        /// everyone else, and for someone whose account went.
        var by: String? = nil
    }

    /// A message on the case (CA5): which side wrote it, the name the
    /// server gives the writer (nil once their account is gone), the
    /// words, when, and whether the reader wrote it. Never an address or
    /// a phone number: the server keeps none.
    struct Message: Equatable, Identifiable {
        let id: String
        /// `reporter` or `member` (`responder` on one written before H6).
        let from: String
        let name: String?
        let text: String
        let at: Date?
        let mine: Bool
    }

    /// The number to call, and who answers it.
    struct Call: Equatable {
        let number: String
        let label: String
    }

    /// Whether a person has looked yet (`waiting`, #214): only while the
    /// case is `sent`. `overdue` once two hours have passed with nobody
    /// else reading it: the app then says so plainly (CA4).
    struct Waiting: Equatable {
        let since: Date?
        let overdue: Bool
    }

    /// Where the cat is (`place`, CA3): exact, with the phone's accuracy,
    /// while the case is open; rounded to about 100 m with no accuracy once
    /// it is closed. Today the server sends it to admins alone; another
    /// issue opens it to every member, and the pages are right both ways:
    /// a map when it is there, nothing when it is not.
    struct Place: Equatable {
        let lat: Double
        let lon: Double
        /// Nil once rounded: the place is approximate.
        let accuracyM: Double?
    }

    /// Someone who said "I'm going" or "The cat is OK", by their name in
    /// the app (`going`, `ok`). An account that went is left out.
    struct Helper: Equatable, Identifiable {
        let userId: String
        let name: String

        var id: String { userId }
    }

    /// `caseId`.
    let id: String
    /// `sent`, `seen`, `going` or `closed`; nil when not sent.
    let status: String?
    let kinds: [String]
    /// "" when the reporter wrote nothing.
    let text: String
    let urgency: String?
    let canStay: String?
    let catId: String?
    let catName: String?
    let catCover: URL?
    let photos: [Photo]
    let createdAt: Date?
    let history: [Step]
    /// How it ended, once closed; nil before.
    let outcome: String?
    let call: Call?
    /// Oldest first, as the server sends them.
    var messages: [Message] = []
    /// Who reported it, in an admin's view; nil to everyone else, who
    /// read "a member".
    var reporter: Person? = nil
    /// How many of the reporter's other cases were closed as false reports
    /// (an admin's view; 0 otherwise).
    var falseReports: Int = 0
    /// Nil for any status but `sent`.
    var waiting: Waiting? = nil
    /// Nil when none was sent, and in any view the server keeps it from.
    var place: Place? = nil
    /// Who said "I'm going", and "The cat is OK" (H6, CA12).
    var going: [Helper] = []
    var ok: [Helper] = []
    /// Whether the reader said each.
    var goingByMe: Bool = false
    var okByMe: Bool = false
    /// The reader reported it: no "I can help", no "The cat is OK", and
    /// "Delete my case" (the server refuses the first two: `own_case`).
    var mine: Bool = false

    // What the server takes and sends (src/common/cases.py), in its order.
    // A Linux test holds these to that file, so the two cannot drift.
    static let kinds = ["hurt", "limping", "eyes", "thin", "still", "kitten", "other"]
    static let urgencies = ["now", "today", "wait"]
    static let stays = ["stay", "back", "no"]
    /// The four steps a case goes through: its `status`.
    static let steps = ["sent", "seen", "going", "closed"]
    /// How a closed case ended (`OUTCOMES`), in the order "Close…" asks:
    /// "The cat is OK" first.
    static let outcomes = ["ok", "vet", "treated", "not_found", "cared_for", "not_needed", "false_report"]
    /// "The cat is OK" from this many people other than the reporter closes
    /// the case (`OKS_TO_CLOSE`).
    static let oksToClose = 2
    /// A message is as long as a case's own words (`MESSAGE_MAX`).
    static let messageLimit = 280

    /// The server says nobody has looked for two hours (`waiting.overdue`).
    var overdue: Bool {
        waiting?.overdue == true
    }

    /// Whether the case is still open: `sent`, `seen` or `going`.
    var isOpen: Bool {
        status.map { CatCase.steps.dropLast().contains($0) } ?? false
    }

    /// What `POST /cases` takes: one to six photos, a note of up to 280.
    static let photoLimit = 6
    static let textLimit = 280

    /// The steps the page marks: those of the history this app knows, the
    /// last time each was reached. A case whose status this app does not
    /// know marks none, and never shows the word.
    func reached(_ step: String) -> Step? {
        guard let status, CatCase.steps.contains(status) else { return nil }
        return history.last { $0.status == step }
    }
}

/// `GET /achievements` (docs/app-plan/04-api.md): the member's points and
/// the level they make, the counters, every badge with whether it is
/// earned, and how points are earned. All of it is the server's; nothing
/// is counted on the phone. A field it left out is a zero, an empty list
/// or nil here, never a crash.
struct Achievements: Equatable {
    struct Level: Equatable {
        let level: Int
        /// The points this level starts at, and the next one starts at
        /// (nil at the top level).
        let from: Int
        let next: Int?
    }

    struct Badge: Equatable, Identifiable {
        let id: String
        let earned: Bool
        let at: Date?
    }

    struct Rule: Equatable, Identifiable {
        let id: String
        let points: Int
    }

    let points: Int
    /// Nil when the server sent none: the page leaves the level out.
    let level: Level?
    let catsMet: Int
    let encounters: Int
    let posts: Int
    /// Sent only with the `feeding` flag on: then the second tile is cats
    /// fed, otherwise encounters.
    let catsFed: Int?
    /// In the server's order.
    let badges: [Badge]
    let rules: [Rule]
}

struct Person: Hashable, Identifiable {
    let userId: String
    let username: String?
    let displayName: String
    let avatar: URL?

    var id: String { userId }

    /// The name a screen shows: the display name, or the username when
    /// there is none (`displayName || username` in the web app).
    var shownName: String {
        displayName.isEmpty ? (username ?? "") : displayName
    }
}

/// `GET /friends?period=…`: whose cats are counted, this month (an Israel
/// month) or in all.
enum FriendsPeriod: String {
    case month, all
}

/// One person of `GET /friends`: the member (`me`) or one of their
/// friends, with how many cats they found in the period. The server sends
/// them most found first, so the podium is the first three.
struct Friend: Equatable, Identifiable {
    let person: Person
    let found: Int
    let me: Bool

    var id: String { person.userId }
}

/// `GET /users/{userId}`: a person as others see them.
struct PersonDetail: Equatable {
    let person: Person
    /// Cats found, in all.
    let found: Int
    let me: Bool
    /// They and the member are friends (`friend == "yes"`), and since when.
    var friend: Bool
    var friendSince: Date?
    /// How many friends the two have in common, never who; nil on one's
    /// own page.
    let mutual: Int?
}

struct Photo: Equatable, Identifiable {
    let id: String
    let thumb: URL?
    let medium: URL?
}

struct Post: Equatable, Identifiable {
    let id: String
    let author: Person
    let catName: String?
    let photos: [Photo]
    let text: String
    var likes: Int
    var liked: Bool
    let createdAt: Date?
    let mine: Bool
    /// Its author alone is told: "pending" while it is being checked,
    /// "hidden" when others cannot see it, "visible" when they can.
    let state: String?
    /// Its author alone is told: it names a new cat an admin has not
    /// confirmed yet (the proposal is still open), so nobody else sees it.
    var heldForNewCat: Bool = false
    /// The campus area it was met in, a place's id (`region` on the card;
    /// the server sends it to the author and their friends alone).
    var region: String? = nil
    /// The cat's id (`cat.catId` on the card), which its name on the card
    /// opens; nil when the card carries none.
    var catId: String? = nil

    /// The area's name in the web app's words (web/regions.json), if it is
    /// a campus place this app knows; nil otherwise, and the card shows
    /// nothing, never the raw id.
    var area: String? {
        region.flatMap { id in Campus.places.first { $0.id == id }?.name }
    }

    /// Its state in the web app's words (`post.state.*`,
    /// `post.waitingNewCat`), when it is not simply public; nil when it is.
    var stateWords: String? {
        if heldForNewCat {
            return "Waiting for an admin to confirm the new cat"
        }
        switch state {
        case "pending": return "Being checked"
        case "hidden": return "Not published"
        case "removed": return "Removed"
        default: return nil
        }
    }
}

/// A campus cat as `GET /cats` lists it. "Which cat?" reads the first
/// three; the gallery and a cat's page the rest. A field the server left
/// out (or sent as null) is nil here, and a screen leaves it out: never a
/// zero or a dash the server did not send.
struct Cat: Equatable, Identifiable {
    let id: String
    /// Nil while it has none.
    let name: String?
    /// The small picture: what a list shows.
    let cover: URL?
    /// The larger one, for the cat of the day.
    var coverMedium: URL? = nil
    /// Where the shown name came from: `poll`, `admin` or `none`.
    var nameSource: String? = nil
    /// A campus place's id (`Campus.places`): where the map puts it.
    var regionId: String? = nil
    /// A coat's id (`Campus.coats`).
    var coat: String? = nil
    /// One decimal, 4.0 for the most popular cat. Nil: none sent (nobody
    /// met it lately, or the `gpa` flag is off).
    var gpa: Double? = nil
    var posts: Int? = nil
    var likes: Int? = nil
    var lastSeenAt: Date? = nil
    var firstSeenAt: Date? = nil
    /// When someone using the app last logged a feeding of it; nil when
    /// nobody has (or the `feeding` flag is off).
    var lastFedAt: Date? = nil

    /// The web app's words for a cat with no name yet (`cat.noName`).
    static let noName = "A cat with no name yet"

    var shownName: String { name ?? Cat.noName }

    /// Its usual place in the web app's words, if it is a campus place.
    var area: String? {
        regionId.flatMap { id in Campus.places.first { $0.id == id }?.name }
    }

    var coatName: String? {
        coat.flatMap { id in Campus.coats.first { $0.id == id }?.name }
    }

    /// The name poll's summary, as words (`cat.namedBy…` in the web app).
    var named: String? {
        Cat.named(by: nameSource)
    }

    /// The words for where a name came from; nil for a source with none.
    static func named(by source: String?) -> String? {
        switch source {
        case "poll": "Named by vote"
        case "admin": "Named by the people who look after the cats"
        case "none": "No name yet"
        default: nil
        }
    }
}

/// `GET /cats`: every public cat, and today's cat of the day (the same
/// for everyone on one Israel day; nil when there is none).
struct CatList: Equatable {
    let cats: [Cat]
    let catOfTheDay: String?
}

/// The caller and one cat (`met` on `GET /cats/{catId}`).
struct Met: Equatable {
    let encounters: Int
    let days: Int
    /// "2026-11-03": the Israel day of the first and of the last.
    let firstDay: Date?
    let lastDay: Date?
}

/// `GET /cats/{catId}`: the cat as the list has it, and more.
struct CatDetail: Equatable {
    let cat: Cat
    /// Nil when it has none.
    let bio: String?
    /// Nil: the caller never met this cat.
    let met: Met?
    /// Newest first.
    let photos: [Photo]
}

/// The name poll as `GET /cats/{catId}/names` answers it, and every write
/// to it (`POST …/names`, `PUT` and `DELETE …/vote`) too: the poll as it
/// is now, which the page draws, never a guess of its own.
struct Poll: Equatable {
    struct Option: Equatable, Identifiable {
        let nameKey: String
        let name: String
        let votes: Int
        /// The option that names the cat (`polls.leader` on the server).
        let leading: Bool
        /// The caller's vote is on it.
        let mine: Bool
        /// The caller's own suggestion, still being checked; nobody else
        /// sees it.
        let pending: Bool

        var id: String { nameKey }
    }

    /// The name the cat goes by now, and why (`poll`, `admin`, `locked`,
    /// `none`), as these options make it. Nil when not sent.
    let name: String?
    let nameSource: String?
    /// Live options most votes first, then the caller's pending ones.
    let options: [Option]
    /// Votes on live options. Nil when not sent.
    let total: Int?
    /// The name an admin set; the poll goes on below it.
    let locked: String?
}

/// One of the member's new-cat proposals as `GET /me/proposals` answers it
/// (`proposal_view` in src/app/handler.py), as My proposals shows it. A
/// field the server left out is empty or nil here, and the row is drawn
/// with what there is.
struct Proposal: Equatable, Identifiable {
    /// `proposalId`; one with none gets its place in the list instead.
    let id: String
    /// "" when the member gave none.
    let nameIdea: String
    /// A campus place's id, "elsewhere", or nil.
    let regionId: String?
    /// `open`, `approved`, `merged` or `rejected` (`STATUSES` in
    /// src/common/proposals.py); nil when not sent.
    let status: String?
    /// The cat it became (approved) or was found to be (merged).
    let catId: String?
    let createdAt: Date?

    /// The statuses this app has words for, in `STATUSES`' order. A Linux
    /// test holds them to src/common/proposals.py.
    static let statuses = ["open", "approved", "merged", "rejected"]

    /// The place's name in the web app's words, if it is a campus place
    /// this app knows; nil otherwise, never the raw id.
    var area: String? {
        regionId.flatMap { id in Campus.places.first { $0.id == id }?.name }
    }

    /// The cat the row opens: only once an admin made it one, or found it
    /// to be one already known.
    var opensCat: String? {
        status == "approved" || status == "merged" ? catId : nil
    }
}

/// What a new-cat proposal is chosen from (`POST /proposals`): the server's
/// fixed lists (src/common/proposals.py) and the campus places
/// (web/regions.json), each with the web app's words (web/i18n/en.json).
/// A copy, held equal to those files by tests/native/test_swift_app.py.
enum Campus {
    struct Choice: Identifiable, Equatable {
        let id: String
        let name: String
    }

    static let coats = [
        Choice(id: "ginger", name: "Ginger"),
        Choice(id: "black", name: "Black"),
        Choice(id: "white", name: "White"),
        Choice(id: "gray", name: "Gray"),
        Choice(id: "tabby", name: "Tabby"),
        Choice(id: "calico", name: "Calico"),
        Choice(id: "tuxedo", name: "Tuxedo"),
    ]

    static let traits = [
        Choice(id: "friendly", name: "Friendly"),
        Choice(id: "shy", name: "Shy"),
        Choice(id: "ear-tipped", name: "Ear-tipped"),
        Choice(id: "kitten", name: "Kitten"),
        Choice(id: "collar", name: "Has a collar"),
    ]

    /// "Where does it hang out?": the places, then "Somewhere else".
    static let places = regions.map { Choice(id: $0.id, name: $0.name) }
    static let elsewhere = Choice(id: "elsewhere", name: "Somewhere else")

    /// A campus place where it is (`regions` in web/regions.json): its
    /// middle and how far it reaches, which the map draws as a circle.
    struct Region: Identifiable, Equatable {
        let id: String
        let name: String
        let lat: Double
        let lon: Double
        let radiusM: Double
    }

    /// The places, in the file's order, with its English names.
    static let regions = [
        Region(id: "engineering", name: "Building 96 · Engineering", lat: 31.2635, lon: 34.8005, radiusM: 120),
        Region(id: "library", name: "Aranne Library", lat: 31.2620, lon: 34.8030, radiusM: 100),
        Region(id: "union", name: "Student Union", lat: 31.2610, lon: 34.8015, radiusM: 100),
        Region(id: "dorms", name: "Dorms", lat: 31.2655, lon: 34.8040, radiusM: 200),
        Region(id: "lawn", name: "Sports lawn", lat: 31.2600, lon: 34.8050, radiusM: 150),
    ]

    /// The file's `placeholder`: the places are stand-ins until the
    /// owner's real ones (O12), and the map says so.
    static let placeholder = true

    /// A feeding spot (`feedingSpots` in web/regions.json): the campus's
    /// set places to leave food or water, each in one of the places.
    struct Spot: Identifiable, Equatable {
        let id: String
        let name: String
        let regionId: String
    }

    /// "Where?" on the feeding sheet, in the file's order.
    static let feedingSpots = [
        Spot(id: "library-steps", name: "Library steps", regionId: "library"),
        Spot(id: "union-yard", name: "Student Union yard", regionId: "union"),
        Spot(id: "dorms-gate", name: "Dorms gate", regionId: "dorms"),
    ]

    /// The spots of the cat's own place first, then the rest, each in the
    /// file's order (`near` in web/social/feeding.js).
    static func spots(near regionId: String?) -> [Spot] {
        feedingSpots.filter { $0.regionId == regionId } + feedingSpots.filter { $0.regionId != regionId }
    }
}

/// Friends' votes on one cat's name, as the feed sends them (`type:
/// "vote"`, `_vote_card` in src/app/handler.py): what the newest of the
/// friends' votes says and which friends say it, over the poll as `GET
/// /cats/{catId}/names` answers it, each name with the friends who chose
/// it. A vote from the card answers with the poll alone, which says
/// nothing of friends: the card keeps who chose what (`withFriends` in
/// web/social/feed.js).
struct NameVote: Equatable, Identifiable {
    /// `cardId`: one card per cat, "vote-{catId}".
    let id: String
    let createdAt: Date?
    let catId: String
    /// The name the cat goes by now, as the poll makes it; nil for none.
    var catName: String?
    let cover: URL?
    /// The name the newest of the friends' votes is for.
    let name: String
    /// The friends who chose `name`, newest first; never empty.
    let voters: [Person]
    /// How many friends have a vote on this cat's name, on any option.
    let friendsVoted: Int
    var poll: Poll
    /// The friends who chose each name, by its key.
    let friends: [String: [Person]]

    /// The caller has a vote on this cat's name.
    var voted: Bool {
        poll.options.contains { $0.mine }
    }

    /// The names the card shows: the first three live ones, and always the
    /// one the card is about, in the last place if it is not among them
    /// (`shown` in web/social/feed.js).
    var shown: [Poll.Option] {
        let live = poll.options.filter { !$0.pending }
        var first = Array(live.prefix(3))
        if let about = live.first(where: { $0.name == name }), !first.contains(where: { $0.nameKey == about.nameKey }), !first.isEmpty {
            first[first.count - 1] = about
        }
        return first
    }

    /// An option's share of the votes, a whole percent, rounded as
    /// JavaScript's `Math.round` does for these.
    func percent(_ option: Poll.Option) -> Int {
        guard let total = poll.total, total > 0 else { return 0 }
        return Int((Double(option.votes) / Double(total) * 100).rounded())
    }
}

/// One card of a list: a post, or friends' votes on a cat's name (the
/// feed's alone).
enum FeedCard: Equatable, Identifiable {
    case post(Post)
    case vote(NameVote)

    var id: String {
        switch self {
        case .post(let post): "post.\(post.id)"
        case .vote(let vote): "vote.\(vote.id)"
        }
    }

    var post: Post? {
        if case .post(let post) = self { return post }
        return nil
    }
}

struct FeedPage {
    /// In the server's order, posts and vote cards mixed.
    let cards: [FeedCard]
    /// Absent on the last page.
    let cursor: String?

    init(cards: [FeedCard], cursor: String?) {
        self.cards = cards
        self.cursor = cursor
    }

    init(posts: [Post], cursor: String?) {
        self.init(cards: posts.map(FeedCard.post), cursor: cursor)
    }

    var posts: [Post] {
        cards.compactMap(\.post)
    }
}

enum Read {
    static func url(_ any: Any?) -> URL? {
        guard let text = any as? String, !text.isEmpty else { return nil }
        return URL(string: text)
    }

    static func int(_ any: Any?) -> Int {
        (any as? NSNumber)?.intValue ?? 0
    }

    static func text(_ any: Any?) -> String? {
        guard let text = any as? String, !text.isEmpty else { return nil }
        return text
    }

    /// The API writes "2026-11-23T15:13:48.123456Z". The system's reader
    /// refuses six digits of fraction, so the fraction is dropped first.
    static func date(_ any: Any?) -> Date? {
        guard let text = any as? String else { return nil }
        let plain = text.replacingOccurrences(of: "\\.[0-9]+", with: "", options: .regularExpression)
        let reader = ISO8601DateFormatter()
        reader.formatOptions = [.withInternetDateTime]
        return reader.date(from: plain)
    }

    static func me(_ json: [String: Any]) -> Me? {
        guard let userId = json["userId"] as? String else { return nil }
        let counters = (json["counters"] as? [String: Any])?["all"] as? [String: Any]
        let terms = json["terms"] as? [String: Any]
        return Me(
            userId: userId,
            username: text(json["username"]),
            displayName: text(json["displayName"]) ?? "",
            avatar: url(json["avatar"]),
            role: text(json["role"]) ?? "user",
            catsMet: int(counters?["catsMet"]),
            encounters: int(counters?["encounters"]),
            termsRequired: (terms?["required"] as? Bool) ?? false,
            termsCurrent: text(terms?["current"]),
            namePending: (json["namePending"] as? Bool) ?? false,
            avatarPending: (json["avatarPending"] as? Bool) ?? false,
            inviteCode: text(json["inviteCode"]),
            achievements: ((json["flags"] as? [String: Any])?["achievements"] as? Bool) ?? false,
            feeding: ((json["flags"] as? [String: Any])?["feeding"] as? Bool) ?? false,
            casesOpen: ((json["cases"] as? [String: Any])?["open"] as? Bool) ?? false,
            caseAlerts: ((json["cases"] as? [String: Any])?["alerts"] as? Bool) ?? false,
            mayOpenCase: ((json["cases"] as? [String: Any])?["member"] as? Bool) ?? false
        )
    }

    /// `GET /cases/info`. Ready only when the server says so and sends a
    /// number with it.
    static func caseInfo(_ json: [String: Any]) -> CaseInfo {
        let number = text(json["number"])
        return CaseInfo(
            ready: (json["ready"] as? Bool) == true && number != nil,
            number: number,
            label: text(json["label"])
        )
    }

    /// One case (`case_view`). One with no id is nil: there is nothing to
    /// open. Anything else left out is drawn as nothing.
    static func catCase(_ json: [String: Any]) -> CatCase? {
        guard let caseId = text(json["caseId"]) else { return nil }
        let cat = json["cat"] as? [String: Any]
        let cover = cat?["cover"] as? [String: Any]
        let call = (json["call"] as? [String: Any]).flatMap { call -> CatCase.Call? in
            guard let number = text(call["number"]) else { return nil }
            return CatCase.Call(number: number, label: text(call["label"]) ?? "")
        }
        return CatCase(
            id: caseId,
            status: text(json["status"]),
            kinds: (json["kinds"] as? [Any] ?? []).compactMap { $0 as? String },
            text: text(json["text"]) ?? "",
            urgency: text(json["urgency"]),
            canStay: text(json["canStay"]),
            catId: text(cat?["catId"]),
            catName: text(cat?["name"]),
            catCover: url(cover?["thumb"]) ?? url(cover?["medium"]),
            photos: (json["photos"] as? [[String: Any]] ?? []).enumerated().map { index, photo in
                Photo(
                    id: text(photo["photoId"]) ?? "\(caseId)-\(index)",
                    thumb: url(photo["thumb"]),
                    medium: url(photo["medium"])
                )
            },
            createdAt: date(json["createdAt"]),
            history: (json["history"] as? [[String: Any]] ?? []).compactMap { step in
                text(step["status"]).map {
                    CatCase.Step(status: $0, at: date(step["at"]), by: text((step["by"] as? [String: Any])?["displayName"]))
                }
            },
            outcome: text(json["outcome"]),
            call: call,
            messages: (json["messages"] as? [[String: Any]] ?? []).compactMap { caseMessage($0) },
            reporter: (json["reporter"] as? [String: Any]).flatMap { sent -> Person? in
                guard sent["userId"] is String else { return nil }
                return person(sent)
            },
            falseReports: int(json["falseReports"]),
            waiting: (json["waiting"] as? [String: Any]).map { waiting in
                CatCase.Waiting(since: date(waiting["since"]), overdue: (waiting["overdue"] as? Bool) ?? false)
            },
            place: casePlace(json["place"]),
            going: helpers(json["going"]),
            ok: helpers(json["ok"]),
            goingByMe: (json["goingByMe"] as? Bool) ?? false,
            okByMe: (json["okByMe"] as? Bool) ?? false,
            mine: (json["mine"] as? Bool) ?? false
        )
    }

    /// `going` and `ok`: one with no id or no name is left out.
    static func helpers(_ value: Any?) -> [CatCase.Helper] {
        (value as? [[String: Any]] ?? []).compactMap { sent in
            guard let userId = text(sent["userId"]), let name = text(sent["displayName"]) else { return nil }
            return CatCase.Helper(userId: userId, name: name)
        }
    }

    /// Where the cat is, when the server sends it. Anything that is not a
    /// place on Earth is none: the page says no location was sent.
    static func casePlace(_ value: Any?) -> CatCase.Place? {
        guard let sent = value as? [String: Any],
              let lat = (sent["lat"] as? NSNumber)?.doubleValue, let lon = (sent["lon"] as? NSNumber)?.doubleValue,
              (-90...90).contains(lat), (-180...180).contains(lon)
        else { return nil }
        let accuracy = (sent["accuracyM"] as? NSNumber)?.doubleValue
        return CatCase.Place(lat: lat, lon: lon, accuracyM: accuracy.flatMap { $0 > 0 ? $0 : nil })
    }

    /// A message on a case (`_message_view`). One with no id is skipped.
    static func caseMessage(_ json: [String: Any]) -> CatCase.Message? {
        guard let messageId = text(json["messageId"]) else { return nil }
        return CatCase.Message(
            id: messageId,
            from: text(json["from"]) ?? "",
            name: text(json["name"]),
            text: (json["text"] as? String) ?? "",
            at: date(json["at"]),
            mine: (json["mine"] as? Bool) ?? false
        )
    }

    /// `GET /cases/mine` and `GET /cases`: in the server's order. One with
    /// no id is skipped.
    static func cases(_ json: [String: Any]) -> [CatCase] {
        (json["cases"] as? [[String: Any]] ?? []).compactMap { catCase($0) }
    }

    /// `GET /achievements` (`_get_achievements` in src/app/handler.py). A
    /// badge or a rule with no id is skipped; anything else left out reads
    /// as nothing.
    static func achievements(_ json: [String: Any]) -> Achievements {
        let level = (json["level"] as? [String: Any]).flatMap { sent -> Achievements.Level? in
            guard let step = number(sent["level"]) else { return nil }
            return Achievements.Level(level: step, from: int(sent["from"]), next: number(sent["next"]))
        }
        let counters = json["counters"] as? [String: Any]
        return Achievements(
            points: int(json["points"]),
            level: level,
            catsMet: int(counters?["catsMet"]),
            encounters: int(counters?["encounters"]),
            posts: int(counters?["posts"]),
            catsFed: number(counters?["catsFed"]),
            badges: (json["badges"] as? [[String: Any]] ?? []).compactMap { badge in
                guard let id = text(badge["id"]) else { return nil }
                return Achievements.Badge(id: id, earned: (badge["earned"] as? Bool) ?? false, at: date(badge["at"]))
            },
            rules: (json["rules"] as? [[String: Any]] ?? []).compactMap { rule in
                guard let id = text(rule["id"]) else { return nil }
                return Achievements.Rule(id: id, points: int(rule["points"]))
            }
        )
    }

    static func person(_ json: [String: Any]?) -> Person {
        Person(
            userId: (json?["userId"] as? String) ?? "",
            username: text(json?["username"]),
            displayName: text(json?["displayName"]) ?? "",
            avatar: url(json?["avatar"])
        )
    }

    /// A post's card. A card of another kind is nil.
    static func post(_ json: [String: Any]) -> Post? {
        if let type = json["type"] as? String, type != "post" { return nil }
        guard let postId = json["postId"] as? String else { return nil }
        let photos = (json["photos"] as? [[String: Any]] ?? []).enumerated().map { index, photo in
            Photo(
                id: (photo["photoId"] as? String) ?? "\(postId)-\(index)",
                thumb: url(photo["thumb"]),
                medium: url(photo["medium"])
            )
        }
        return Post(
            id: postId,
            author: person(json["author"] as? [String: Any]),
            catName: text((json["cat"] as? [String: Any])?["name"]),
            photos: photos,
            text: (json["text"] as? String) ?? "",
            likes: int(json["likes"]),
            liked: (json["liked"] as? Bool) ?? false,
            createdAt: date(json["createdAt"]),
            mine: (json["mine"] as? Bool) ?? false,
            state: text(json["state"]),
            heldForNewCat: text((json["proposal"] as? [String: Any])?["status"]) == "open",
            region: text(json["region"]),
            catId: text((json["cat"] as? [String: Any])?["catId"])
        )
    }

    /// A number the server sent, or nil when it sent none (or null).
    static func number(_ any: Any?) -> Int? {
        (any as? NSNumber)?.intValue
    }

    /// A day as the API writes it, "2026-11-03".
    static func day(_ any: Any?) -> Date? {
        guard let text = any as? String else { return nil }
        let reader = DateFormatter()
        reader.locale = Locale(identifier: "en_US_POSIX")
        reader.timeZone = TimeZone(identifier: "UTC")
        reader.dateFormat = "yyyy-MM-dd"
        return reader.date(from: text)
    }

    /// One cat of `GET /cats` or `GET /cats/{catId}`. One with no id is
    /// nil; one with no name or no photo is kept.
    static func cat(_ json: [String: Any]) -> Cat? {
        guard let catId = text(json["catId"]) else { return nil }
        let cover = json["cover"] as? [String: Any]
        return Cat(
            id: catId,
            name: text(json["name"]),
            cover: url(cover?["thumb"]) ?? url(cover?["medium"]),
            coverMedium: url(cover?["medium"]) ?? url(cover?["thumb"]),
            nameSource: text(json["nameSource"]),
            regionId: text(json["regionId"]),
            coat: text(json["coat"]),
            gpa: (json["gpa"] as? NSNumber)?.doubleValue,
            posts: number(json["posts"]),
            likes: number(json["likes"]),
            lastSeenAt: date(json["lastSeenAt"]),
            firstSeenAt: date(json["firstSeenAt"]),
            lastFedAt: date(json["lastFedAt"])
        )
    }

    /// `GET /cats`: every public cat, in the server's order.
    static func cats(_ json: [String: Any]) -> [Cat] {
        (json["cats"] as? [[String: Any]] ?? []).compactMap { Read.cat($0) }
    }

    /// `GET /cats` whole: the cats and the cat of the day, which is left
    /// out if it is not one of them.
    static func catList(_ json: [String: Any]) -> CatList {
        let listed = Read.cats(json)
        let today = text(json["catOfTheDay"])
        return CatList(cats: listed, catOfTheDay: listed.contains { $0.id == today } ? today : nil)
    }

    /// `GET /cats/{catId}`.
    static func catDetail(_ json: [String: Any]) -> CatDetail? {
        guard let body = json["cat"] as? [String: Any], let read = Read.cat(body) else { return nil }
        let met = (body["met"] as? [String: Any]).map { met in
            Met(
                encounters: int(met["encounters"]),
                days: int(met["days"]),
                firstDay: day(met["firstDay"]),
                lastDay: day(met["lastDay"])
            )
        }
        let photos = (body["photos"] as? [[String: Any]] ?? []).enumerated().map { index, photo in
            Photo(
                id: (photo["photoId"] as? String) ?? "\(read.id)-\(index)",
                thumb: url(photo["thumb"]),
                medium: url(photo["medium"])
            )
        }
        return CatDetail(cat: read, bio: text(body["bio"]), met: met, photos: photos)
    }

    /// `GET /me/cats`: every cat the member met, by its id, read as `met`
    /// on a cat's page is. One with no id is skipped.
    static func meCats(_ json: [String: Any]) -> [String: Met] {
        var found: [String: Met] = [:]
        for cat in json["cats"] as? [[String: Any]] ?? [] {
            guard let catId = text(cat["catId"]) else { continue }
            found[catId] = Met(
                encounters: int(cat["encounters"]),
                days: int(cat["days"]),
                firstDay: day(cat["firstDay"]),
                lastDay: day(cat["lastDay"])
            )
        }
        return found
    }

    /// The name poll (`_names_view` in src/app/handler.py). An option with
    /// no key or no name is skipped; an answer with no options at all is
    /// not a poll.
    static func poll(_ json: [String: Any]) -> Poll? {
        guard let options = json["options"] as? [[String: Any]] else { return nil }
        return Poll(
            name: text(json["name"]),
            nameSource: text(json["nameSource"]),
            options: options.compactMap { option in
                guard let key = text(option["nameKey"]), let name = text(option["name"]) else { return nil }
                return Poll.Option(
                    nameKey: key,
                    name: name,
                    votes: int(option["votes"]),
                    leading: (option["leading"] as? Bool) ?? false,
                    mine: (option["mine"] as? Bool) ?? false,
                    pending: (option["pending"] as? Bool) ?? false
                )
            },
            total: number(json["total"]),
            locked: text(json["locked"])
        )
    }

    /// `GET /friends`: the people in the server's order. One with no id is
    /// skipped.
    static func friends(_ json: [String: Any]) -> [Friend] {
        (json["people"] as? [[String: Any]] ?? []).compactMap { row in
            guard text(row["userId"]) != nil else { return nil }
            return Friend(person: person(row), found: int(row["found"]), me: (row["me"] as? Bool) ?? false)
        }
    }

    /// `GET /blocks`: the people the member blocked, in the server's order
    /// (newest first). One with no id, or with neither a name nor a
    /// username, is skipped: there is nobody to show or to unblock.
    static func blocks(_ json: [String: Any]) -> [Person] {
        (json["people"] as? [[String: Any]] ?? []).compactMap { row in
            guard text(row["userId"]) != nil else { return nil }
            let shown = person(row)
            return shown.shownName.isEmpty ? nil : shown
        }
    }

    /// `GET /me/proposals`: the member's proposals in the server's order
    /// (newest first). Every one is kept, whatever it left out: one with no
    /// id is known by its place in the list.
    static func proposals(_ json: [String: Any]) -> [Proposal] {
        (json["proposals"] as? [[String: Any]] ?? []).enumerated().map { index, row in
            Proposal(
                id: text(row["proposalId"]) ?? "proposal-\(index)",
                nameIdea: text(row["nameIdea"]) ?? "",
                regionId: text(row["regionId"]),
                status: text(row["status"]),
                catId: text(row["catId"]),
                createdAt: date(row["createdAt"])
            )
        }
    }

    /// `GET /users/{userId}`.
    static func personDetail(_ json: [String: Any]) -> PersonDetail? {
        guard let body = json["person"] as? [String: Any], text(body["userId"]) != nil else { return nil }
        return PersonDetail(
            person: person(body),
            found: int(body["found"]),
            me: (body["me"] as? Bool) ?? false,
            friend: text(body["friend"]) == "yes",
            friendSince: date(body["friendSince"]),
            mutual: number(body["mutual"])
        )
    }

    /// Friends' votes on a cat's name. One with a field left out (no
    /// card id, no cat, no name, no voters, no poll, or a name that is not
    /// one of the poll's) is nil: skipped, never drawn half.
    static func vote(_ json: [String: Any]) -> NameVote? {
        guard text(json["type"]) == "vote",
              let cardId = text(json["cardId"]),
              let cat = json["cat"] as? [String: Any],
              let catId = text(cat["catId"]),
              let name = text(json["name"]),
              let pollJson = json["poll"] as? [String: Any],
              let poll = Read.poll(pollJson)
        else { return nil }
        let voters = (json["voters"] as? [[String: Any]] ?? [])
            .filter { text($0["userId"]) != nil }
            .map { person($0) }
        guard !voters.isEmpty, poll.options.contains(where: { !$0.pending }) else { return nil }
        var friends: [String: [Person]] = [:]
        for option in pollJson["options"] as? [[String: Any]] ?? [] {
            guard let key = text(option["nameKey"]) else { continue }
            friends[key] = (option["friends"] as? [[String: Any]] ?? [])
                .filter { text($0["userId"]) != nil }
                .map { person($0) }
        }
        let cover = cat["cover"] as? [String: Any]
        return NameVote(
            id: cardId,
            createdAt: date(json["createdAt"]),
            catId: catId,
            catName: text(cat["name"]),
            cover: url(cover?["thumb"]) ?? url(cover?["medium"]),
            name: name,
            voters: voters,
            friendsVoted: max(int(json["friendsVoted"]), voters.count),
            poll: poll,
            friends: friends
        )
    }

    /// A page of cards in the server's order. A card of a kind this app
    /// does not know, or one it cannot read whole, is skipped.
    static func page(_ json: [String: Any]) -> FeedPage {
        let cards = json["cards"] as? [[String: Any]] ?? []
        return FeedPage(
            cards: cards.compactMap { card -> FeedCard? in
                if let vote = vote(card) { return .vote(vote) }
                return post(card).map(FeedCard.post)
            },
            cursor: text(json["cursor"])
        )
    }
}
