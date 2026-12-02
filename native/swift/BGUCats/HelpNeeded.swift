import SwiftUI

/// Feed's second tab, "Help needed" (docs/ui-v4-spec.md, §5): the open
/// cases, newest first, each an emergency card with no photo. What the
/// member may read decides which cases: a responder reads every open case
/// (`GET /cases?state=open`), anyone else in the small circle their own
/// (`GET /cases/mine`, the open ones). Nobody else reads anything, and
/// Feed shows no "Help needed" at all. Missing animals have no data yet
/// (docs/app-plan/10-lost.md): no card for them here.
@MainActor
final class HelpModel: ObservableObject {
    enum Phase: Equatable {
        case loading
        case loaded
        case failed
    }

    /// Open ones only, newest first.
    @Published private(set) var cases: [CatCase] = []
    @Published private(set) var phase: Phase = .loading

    private let world: World
    private var opened = false
    private var reading = false

    init(world: World) {
        self.world = world
    }

    /// Whether the member may see cases at all (`GET /me`'s `cases`).
    static func reads(_ me: Me) -> Bool {
        me.casesMember || me.casesResponder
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
            let read: [CatCase]
            if me.casesResponder {
                read = try await world.backend.openCases()
            } else {
                read = try await world.backend.myCases()
            }
            cases = HelpModel.stillOpen(read)
            phase = .loaded
            // How many, never which.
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

    /// `sent`, `seen` or `going`, newest first.
    static func stillOpen(_ read: [CatCase]) -> [CatCase] {
        read.filter { CatCase.steps.dropLast().contains($0.status ?? "") }
            .sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
    }
}

/// One open case, as the design's emergency card (`26:274`): the red tag
/// and its age, a title from what is wrong, the cat it may be, the words,
/// "On the way" once a responder said so, and the actions. Never a place
/// in words, and no distance: the phone's place is not read here. The
/// card opens the case's page; "Possibly {cat}" the cat's.
struct EmergencyCard: View {
    let shown: CatCase
    let world: World
    /// A responder may act on the case: "I can help" and the map are theirs.
    let responder: Bool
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
            if shown.status == "going" {
                Label(HelpWords.onTheWay, systemImage: "figure.walk")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.green)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(HelpWords.onTheWay)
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
            if responder {
                Button(HelpWords.canHelp, action: open)
                    .buttonStyle(.glassProminent)
                    .tint(.red)
                    .controlSize(.large)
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
            // The exact place is a responder's alone, as on the case's
            // page; the trail says Maps was opened, never where.
            if responder, let place = shown.place, let address = CasePlaceSection.maps(place) {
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
    static let onTheWay = "On the way"
    static let shareLabel = "Share"
    static let notDesigned = "Not designed yet"
    static let notDesignedNote = "This screen comes with its design."
    static let noMatch = "Nothing found"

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

    /// What Share sends: the title and the cat it may be. Never a place.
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
