import SwiftUI

/// Feed's second tab, "Help needed" (docs/ui-v4-spec.md, §5; H7 of
/// docs/app-plan/09-cases.md): every open case (`GET /cases`), in the
/// server's order (the most urgent first, the oldest first within each),
/// each an emergency card with no photo. Every member reads them while the
/// account has cases (`GET /me`'s `cases.open`); with the flag off Feed
/// shows no "Help needed" at all. Missing animals have no data yet
/// (docs/app-plan/10-lost.md): no card for them here.
@MainActor
final class HelpModel: ObservableObject {
    enum Phase: Equatable {
        case loading
        case loaded
        case failed
    }

    /// The open ones, in the server's order.
    @Published private(set) var cases: [CatCase] = []
    @Published private(set) var phase: Phase = .loading
    /// The case whose "I can help" is on its way.
    @Published private(set) var helping: String?
    /// An "I can help" refused, in words; the alert shows it.
    @Published var said: String?

    private let world: World
    private var opened = false
    private var reading = false
    /// The server asked for the terms although the account said they were
    /// accepted: the next tap reads the account again and asks.
    private var termsChanged = false

    init(world: World) {
        self.world = world
    }

    /// Whether the member sees cases at all (`GET /me`'s `cases.open`).
    static func reads(_ me: Me) -> Bool {
        me.casesOpen
    }

    /// The red dot after "Help needed".
    var anyOpen: Bool {
        !cases.isEmpty
    }

    /// The first read, when Feed opens: the dot needs it.
    func open(_ me: Me) async {
        guard !opened else { return }
        opened = true
        await refresh(me)
    }

    func refresh(_ me: Me) async {
        guard HelpModel.reads(me), !reading else { return }
        reading = true
        defer { reading = false }
        do {
            let read = try await world.backend.openCases()
            cases = HelpModel.stillOpen(read)
            phase = .loaded
            // How many, never which.
            world.trail.mark("cases: help needed")
            world.trail.mark("help: \(cases.count) open")
        } catch {
            if FeedModel.signInEnded(error) { return }
            world.trail.mark("help: not read (\((error as? ApiError)?.status ?? 0))")
            // What is on screen stays; with nothing, the tab says so.
            if cases.isEmpty {
                phase = .failed
            }
        }
    }

    /// `sent`, `seen` or `going`, in the server's order: a case closed or
    /// of a status this app does not know is left out, never moved.
    static func stillOpen(_ read: [CatCase]) -> [CatCase] {
        read.filter(\.isOpen)
    }

    /// "I can help" (`PUT /cases/{caseId}/going`), or "I'm going" taken
    /// back (`DELETE`): the card shows the case as the server answers it.
    /// A case closed meanwhile leaves the list, and the alert says so.
    func help(_ shown: CatCase, session: Session) async {
        guard helping == nil, !shown.mine else { return }
        do {
            guard try await session.termsFirst(changed: termsChanged) else { return }
        } catch {
            if FeedModel.signInEnded(error) { return }
            said = (error as? ApiError)?.message ?? CasesWords.tryAgain
            return
        }
        termsChanged = false
        helping = shown.id
        defer { helping = nil }
        do {
            let now = try await world.backend.going(caseId: shown.id, on: !shown.goingByMe)
            replace(now)
        } catch {
            if FeedModel.signInEnded(error) { return }
            let refusal = error as? ApiError
            switch refusal?.code {
            case "closed":
                if let current = refusal?.current {
                    replace(current)
                }
                said = CasesWords.isClosed
            case "gone":
                cases.removeAll { $0.id == shown.id }
                said = CasesWords.isDeleted
            case "terms_required":
                termsChanged = true
                said = CasesWords.notMoved(code: refusal?.code, message: "")
            default:
                said = CasesWords.notMoved(code: refusal?.code, message: refusal?.message ?? CasesWords.tryAgain)
            }
        }
    }

    /// The case as the server has it now, in its place; out of the list
    /// once it is closed.
    private func replace(_ now: CatCase) {
        if now.isOpen {
            cases = cases.map { $0.id == now.id ? now : $0 }
        } else {
            cases.removeAll { $0.id == now.id }
        }
    }
}

/// One open case, as the design's emergency card (`26:274`): the red tag
/// and its age, a title from what is wrong, the cat it may be, the words,
/// how many are on the way, and the actions: "I can help" (or "I'm going",
/// taken back with a tap), Share, and the map when the case carries a
/// place. The member's own case says so and has no "I can help". Never a
/// place in words, and no distance: the phone's place is not read here.
/// The card opens the case's page; "Possibly {cat}" the cat's.
struct EmergencyCard: View {
    let shown: CatCase
    let world: World
    /// This card's "I can help" is on its way.
    let helping: Bool
    let help: () -> Void
    let open: () -> Void
    let openCat: (String) -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(HelpWords.emergency)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.red)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.red.opacity(0.15), in: Capsule())
                if let at = shown.createdAt {
                    Text(HelpWords.age(of: at, now: world.now()))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("case.age.\(shown.id)")
                }
                Spacer(minLength: 0)
                if shown.mine {
                    Text(HelpWords.yourCase)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("case.yours.\(shown.id)")
                }
            }
            Text(HelpWords.title(shown.kinds))
                .font(.headline)
                .accessibilityIdentifier("case.title.\(shown.id)")
            if let catId = shown.catId, let name = shown.catName {
                Button {
                    openCat(catId)
                } label: {
                    HStack(spacing: 2) {
                        Text(HelpWords.possibly(name))
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.orange)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(HelpWords.possibly(name))
                .accessibilityIdentifier("case.cat.\(shown.id)")
            }
            if !shown.text.isEmpty {
                Text(shown.text)
                    .font(.body)
            }
            // Marked, not moved: the order stays the server's.
            if shown.overdue {
                Label(CasesWords.waitingLong, systemImage: "clock.badge.exclamationmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(CasesWords.waitingLong)
                    .accessibilityIdentifier("case.waiting.\(shown.id)")
            }
            if !shown.going.isEmpty {
                Label(HelpWords.onTheWay(shown.going.count), systemImage: "figure.walk")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.green)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(HelpWords.onTheWay(shown.going.count))
                    .accessibilityIdentifier("case.going.\(shown.id)")
            }
            actions
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 28))
        .contentShape(RoundedRectangle(cornerRadius: 28))
        .onTapGesture(perform: open)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("case.\(shown.id)")
    }

    private var actions: some View {
        HStack(spacing: 10) {
            // Not on one's own case: the server refuses it (`own_case`).
            if !shown.mine {
                Button(action: help) {
                    HStack(spacing: 6) {
                        Text(shown.goingByMe ? CasesWords.imGoing : HelpWords.canHelp)
                        if helping {
                            ProgressView()
                        }
                    }
                }
                .buttonStyle(.glassProminent)
                .tint(.red)
                .controlSize(.large)
                .disabled(helping)
                .accessibilityIdentifier("case.help.\(shown.id)")
            }
            Spacer(minLength: 0)
            ShareLink(item: HelpWords.share(shown)) {
                Image(systemName: "square.and.arrow.up")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel(HelpWords.shareLabel)
            .accessibilityIdentifier("case.share.\(shown.id)")
            // Only when the case carries a place; the trail says Maps was
            // opened, never where.
            if let place = shown.place, let address = CaseView.maps(place) {
                Button {
                    world.trail.mark("help: opened in Maps")
                    openURL(address)
                } label: {
                    Image(systemName: "map")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .glassEffect(.regular.interactive(), in: .circle)
                .accessibilityLabel(CasesWords.openInMaps)
                .accessibilityIdentifier("case.map.\(shown.id)")
            }
        }
    }
}

/// "Report missing", from the "+" on Help needed: not designed yet
/// (docs/ui-v4-spec.md, §17), a plain page titled with its name.
struct ReportMissingView: View {
    var body: some View {
        ContentUnavailableView {
            Label(HelpWords.notDesigned, systemImage: "magnifyingglass")
        } description: {
            Text(HelpWords.notDesignedNote)
        }
        .navigationTitle(HelpWords.reportMissing)
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("missing.placeholder")
    }
}

/// A case's page on Feed's stack.
struct CaseRoute: Hashable {
    let id: String
}

/// "Report missing" on Feed's stack.
struct MissingRoute: Hashable {}

/// The words of Feed's top bar, its two tabs and the emergency card. The
/// design's own (docs/ui-v4-spec.md, §4, §5): as few as can say it.
enum HelpWords {
    static let feed = "Feed"
    static let helpNeeded = "Help needed"
    static let casesOpen = "Help needed, cases open"
    static let search = "Search"
    static let clear = "Clear"
    static let newPost = "New post"
    static let newReport = "New report"
    static let reportEmergency = "Report emergency"
    static let reportMissing = "Report missing"
    static let emergency = "EMERGENCY"
    static let canHelp = "I can help"
    static let yourCase = "Your case"
    static let noneOpen = "No one needs help right now."
    static let shareLabel = "Share"
    static let notDesigned = "Not designed yet"
    static let notDesignedNote = "This screen comes with its design."
    static let noMatch = "Nothing found"

    /// "2 on the way", in green under the note.
    static func onTheWay(_ count: Int) -> String {
        "\(count) on the way"
    }

    /// "Possibly Mitzi".
    static func possibly(_ name: String) -> String {
        "Possibly \(name)"
    }

    /// The card's title, from the first kind of trouble this app knows.
    static func title(_ kinds: [String]) -> String {
        for kind in kinds {
            switch kind {
            case "hurt": return "Injured cat"
            case "limping": return "Limping cat"
            case "eyes": return "Cat with sore eyes"
            case "thin": return "Very thin cat"
            case "still": return "Cat not moving"
            case "kitten": return "Kitten alone"
            case "other": return "Cat in trouble"
            default: continue
            }
        }
        return "Cat in trouble"
    }

    /// How long ago the case was opened: "Just now", "12 min", "3 hr",
    /// "2 days", one unit only.
    static func age(of at: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(at))
        if seconds < 60 {
            return "Just now"
        }
        let format = DateComponentsFormatter()
        format.unitsStyle = .short
        format.maximumUnitCount = 1
        format.allowedUnits = seconds < 3600 ? [.minute] : seconds < 86400 ? [.hour] : [.day]
        return format.string(from: seconds) ?? "Just now"
    }

    /// What Share sends, from the card and the page: a plain sentence, the
    /// title and the cat it may be. Never a place, never a person.
    static func share(_ shown: CatCase) -> String {
        var words = "A cat needs help: \(title(shown.kinds))"
        if let name = shown.catName {
            words += ", possibly \(name)"
        }
        return words + ". BGU Cats"
    }

    /// Whether a case matches the search: its title, its cat or its words,
    /// whatever the case and accents.
    static func matches(_ shown: CatCase, _ search: String) -> Bool {
        let wanted = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else { return true }
        return [title(shown.kinds), shown.catName ?? "", shown.text].contains {
            $0.range(of: wanted, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }
}

/// When Feed's top bar folds (docs/ui-v4-spec.md, §4, phase 1): after more
/// than 24 pt down past the last change of direction, once the offset is
/// above 60 pt; open again at 8 pt or less, or after more than 24 pt up.
/// A class, so following the offset draws nothing: only a change of
/// `folded` does.
final class BarFold {
    private var last: CGFloat = 0
    private var turn: CGFloat = 0
    private var down = true

    /// The bar's state after the scroll view's offset moved to `offset`.
    func follow(_ offset: CGFloat, folded: Bool) -> Bool {
        defer { last = offset }
        if offset <= 8 {
            turn = offset
            down = true
            return false
        }
        let moved = offset - last
        if moved == 0 {
            return folded
        }
        let goingDown = moved > 0
        if goingDown != down {
            down = goingDown
            turn = last
        }
        if down && offset > 60 && offset - turn > 24 {
            return true
        }
        if !down && turn - offset > 24 {
            return false
        }
        return folded
    }

    /// A new page under the bar: it starts from the top.
    func reset() {
        last = 0
        turn = 0
        down = true
    }
}
