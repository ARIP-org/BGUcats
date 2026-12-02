import SwiftUI

/// The web app's words for the poll (`poll.*` in web/i18n/en.json), held
/// equal to them by tests/native/test_swift_app.py.
enum PollWords {
    static let title = "Name poll"
    static let lead = "Suggest your own name or vote for the one you like."
    static let leading = "LEADING"
    static let checking = "Being checked"
    static let suggest = "Suggest a name"
    static let suggestButton = "Suggest"
    static let suggested = "Your name is in"
    static let notAccepted = "That name was not accepted."
    static let tryAgain = "The poll just changed. Try again."
    static let slowDown = "That's enough for now. Try again later."

    /// `poll.locked`.
    static func locked(_ name: String) -> String {
        "The people who look after the cats have set the name: \(name). The poll goes on."
    }

    /// `poll.votes`.
    static func votes(_ count: Int) -> String {
        count == 1 ? "1 vote" : "\(count) votes"
    }

    /// `error.generic`.
    static func generic(_ message: String) -> String {
        "Something went wrong: \(message)"
    }
}

/// The name poll on a cat's page (`GET /cats/{catId}/names`, the web app's
/// `web/social/poll.js`). Every write answers with the poll as it is now,
/// and that answer is what is drawn: nothing is counted on the phone
/// before the server has. The terms come before a vote or a suggestion;
/// taking a vote back writes nothing others read and asks nothing.
@MainActor
final class PollModel: ObservableObject {
    @Published private(set) var poll: Poll?
    /// A write is on its way: the options and Suggest wait for it.
    @Published private(set) var busy = false
    /// What went wrong, in the web app's words.
    @Published var note: String?
    /// The last suggestion went in (`poll.suggested`).
    @Published private(set) var suggested = false

    private let world: World
    private let session: Session
    private let catId: String

    init(world: World, session: Session, catId: String) {
        self.world = world
        self.session = session
        self.catId = catId
    }

    private enum Write {
        case vote(String)
        case unvote
        case suggest(String)

        /// What the trail calls it.
        var kind: String {
            switch self {
            case .vote: "vote"
            case .unvote: "vote taken back"
            case .suggest: "suggestion"
            }
        }
    }

    /// The first read, and a pull to refresh. A poll that cannot be read
    /// leaves the one on screen, or none: the page above it stands alone.
    func read() async {
        do {
            poll = try await world.backend.names(catId: catId)
        } catch {
            // A sign-in that ended is the session's to say; anything else
            // leaves the poll as it was.
        }
    }

    /// A tap on an option: the member's vote moves to it, or, on their own
    /// choice, is taken back. True when the server took it; `poll` is then
    /// its answer, and otherwise `note` says why. The feed's vote card
    /// sends its votes through here too (`FeedModel.choose`).
    @discardableResult
    func choose(_ option: Poll.Option) async -> Bool {
        await send(option.mine ? .unvote : .vote(option.nameKey))
    }

    /// A name typed, cleaned as the web app does before sending. True when
    /// it went in, so the field is emptied.
    func suggest(_ typed: String) async -> Bool {
        let name = PollModel.clean(typed)
        guard !name.isEmpty else { return false }
        suggested = false
        let went = await send(.suggest(name))
        suggested = went
        return went
    }

    /// Runs of spaces as one, none at either end.
    static func clean(_ typed: String) -> String {
        typed.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private func perform(_ write: Write) async throws -> Poll {
        switch write {
        case .vote(let key):
            return try await world.backend.vote(catId: catId, nameKey: key)
        case .unvote:
            return try await world.backend.unvote(catId: catId)
        case .suggest(let name):
            return try await world.backend.suggest(catId: catId, name: name)
        }
    }

    private func send(_ write: Write) async -> Bool {
        guard !busy else { return false }
        busy = true
        defer { busy = false }
        // `changed`: the server refused for the terms although the account
        // said they were accepted; the account is read again and the
        // person asked once more.
        var changed = false
        while true {
            if changed || !isUnvote(write) {
                do {
                    guard try await session.termsFirst(changed: changed) else { return false }
                } catch {
                    if FeedModel.signInEnded(error) { return false }
                    note = (error as? ApiError)?.message ?? "Try again."
                    return false
                }
            }
            do {
                let now = try await perform(write)
                poll = now
                world.trail.mark(PollModel.done(write, now))
                return true
            } catch {
                let refusal = error as? ApiError
                let status = refusal.map { "\($0.status)" } ?? "no answer"
                world.trail.mark("poll: \(write.kind) refused (\(status))")
                if FeedModel.signInEnded(error) { return false }
                switch refusal?.code ?? "" {
                case "terms_required" where !changed:
                    changed = true
                    continue
                case "not_accepted":
                    note = PollWords.notAccepted
                case "try_again", "gone":
                    // The poll moved under the member: what it is now, then
                    // the words.
                    await read()
                    note = PollWords.tryAgain
                case "rate_limited":
                    note = PollWords.slowDown
                default:
                    if let refusal, refusal.status != 0 {
                        note = PollWords.generic(refusal.message)
                    } else {
                        note = refusal?.message ?? "Try again."
                    }
                }
                return false
            }
        }
    }

    private func isUnvote(_ write: Write) -> Bool {
        if case .unvote = write { return true }
        return false
    }

    /// The trail's line for a write that went, with what the answer says
    /// of it: never the name, its key or the cat.
    private static func done(_ write: Write, _ poll: Poll) -> String {
        switch write {
        case .vote:
            return "poll: voted"
        case .unvote:
            return "poll: vote taken back"
        case .suggest:
            let chosen = poll.options.first { $0.mine }
            let state = chosen == nil ? "not in the poll" : chosen?.pending == true ? "being checked" : "merged"
            return "poll: suggested, \(state)"
        }
    }
}

/// The poll as the page draws it (`docs/ui-v4-spec.md`, §7): its title
/// and the count of votes; the options as 48 pt rows, most votes first,
/// the member's choice orange with a check, the others grey, each with
/// its share of the votes once the member has voted (none before, so
/// the count does not sway the vote), their own name "Being checked";
/// and "Suggest a name", a large glass button that asks for the name in
/// the system's alert. Hidden once the cat has its final name, the one
/// the people who look after the cats set (`locked`).
struct NamePollSection: View {
    @ObservedObject var model: PollModel
    @State private var typed = ""
    /// The alert with the field is up.
    @State private var asking = false

    var body: some View {
        if let poll = model.poll, poll.locked == nil {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text(PollWords.title)
                        .font(.headline)
                    Spacer()
                    if let total = poll.total {
                        Text(PollWords.votes(total))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("poll.total")
                    }
                }

                if !poll.options.isEmpty {
                    VStack(spacing: 8) {
                        ForEach(poll.options) { option in
                            PollRow(option: option, share: NamePollSection.share(option, in: poll)) {
                                Task { await model.choose(option) }
                            }
                            .disabled(model.busy)
                        }
                    }
                }

                Button {
                    asking = true
                } label: {
                    Label(PollWords.suggest, systemImage: "plus")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .controlSize(.large)
                .disabled(model.busy)
                .accessibilityIdentifier("poll.suggest")
                .alert(PollWords.suggest, isPresented: $asking) {
                    TextField(PollWords.suggest, text: $typed)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("poll.field")
                    Button("Cancel", role: .cancel) {}
                    Button(PollWords.suggestButton, action: send)
                        .accessibilityIdentifier("poll.send")
                }
                .onChange(of: typed) { _, now in
                    let cut = ScanFlow.cut(now, to: ScanFlow.nameLimit)
                    if cut != now {
                        typed = cut
                    }
                }

                if model.suggested {
                    Label(PollWords.suggested, systemImage: "checkmark.circle")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(PollWords.suggested)
                        .accessibilityIdentifier("poll.suggested")
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 24))
            .padding(.horizontal, 16)
            .alert("That did not work", isPresented: Binding(get: { model.note != nil }, set: { if !$0 { model.note = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.note ?? "")
            }
        }
    }

    /// An option's share of the votes, in whole percent, once the member
    /// has a vote in the poll; nil before, for a name still being checked
    /// (not counted yet), and when the server sent no total.
    static func share(_ option: Poll.Option, in poll: Poll) -> Int? {
        guard poll.options.contains(where: \.mine), !option.pending, let total = poll.total, total > 0 else {
            return nil
        }
        return Int((Double(option.votes) * 100 / Double(total)).rounded())
    }

    /// The name as typed, sent once the alert is down: the terms' dialog
    /// may come next, and a dialog shown while another still slides away
    /// is not shown at all.
    private func send() {
        let name = typed
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            if await model.suggest(name) {
                typed = ""
            }
        }
    }
}

/// One option, 48 pt: the name, "Being checked" under the member's own
/// one, and its share once the member has voted; the member's choice
/// orange with a check. A tap votes for it, or takes the vote back.
/// VoiceOver hears the votes and the leader, as before the design.
private struct PollRow: View {
    let option: Poll.Option
    let share: Int?
    let tap: () -> Void

    var body: some View {
        Button(action: tap) {
            HStack(spacing: 10) {
                if option.mine {
                    Image(systemName: "checkmark.circle.fill")
                        .imageScale(.large)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.name)
                        .fontWeight(option.mine ? .semibold : .regular)
                    if option.pending {
                        Text(PollWords.checking)
                            .font(.caption)
                            .foregroundStyle(option.mine ? AnyShapeStyle(Color.orange.opacity(0.8)) : AnyShapeStyle(HierarchicalShapeStyle.secondary))
                    }
                }
                Spacer()
                if let share {
                    Text("\(share)%")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                }
            }
            .foregroundStyle(option.mine ? AnyShapeStyle(Color.orange) : AnyShapeStyle(HierarchicalShapeStyle.primary))
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(
                option.mine ? AnyShapeStyle(Color.orange.opacity(0.16)) : AnyShapeStyle(Color(.tertiarySystemFill)),
                in: RoundedRectangle(cornerRadius: 14)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(option.mine ? "chosen" : "not chosen")
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(option.mine ? .isSelected : [])
        .accessibilityIdentifier("poll.option.\(option.nameKey)")
    }

    private var label: String {
        var parts = [option.name, PollWords.votes(option.votes)]
        if option.leading {
            parts.append(PollWords.leading)
        }
        if option.pending {
            parts.append(PollWords.checking)
        }
        return parts.joined(separator: ", ")
    }
}
