import SwiftUI
import UIKit

/// "Invite friends" (the web app's `InviteSheet` in web/social/friends.js,
/// and its words), opened from the friends page: the member's own link,
/// to share with the system's share sheet or copy; and a field for a link a
/// friend sent, which makes the two friends (`POST /invites/{code}/accept`).
/// Until a link can open the app by itself (N4), pasting is how a link
/// reaches it. The system's own `List`, `ShareLink`, `TextField` and buttons.
///
/// The pasteboard is written on "Copy link" and never read: the member
/// pastes into the field with the system's own Paste, so iOS shows no
/// "pasted from" notice the app caused.
struct InviteView: View {
    let world: World
    let session: Session
    @StateObject private var model: InviteModel
    @Environment(\.dismiss) private var dismiss
    /// A friend made: the friends page reads again and says so.
    private let added: (Person) -> Void

    init(world: World, session: Session, added: @escaping (Person) -> Void) {
        self.world = world
        self.session = session
        self.added = added
        _model = StateObject(wrappedValue: InviteModel(world: world, session: session))
    }

    /// The member's link, built on the phone from the code `GET /me` carries.
    private var link: URL? {
        session.me?.inviteCode.flatMap(Invite.link)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(InviteWords.body)
                    if let link {
                        HStack(spacing: 10) {
                            Image(systemName: "link")
                                .foregroundStyle(.secondary)
                            Text(link.absoluteString)
                                .font(.callout.monospaced())
                                .textSelection(.enabled)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(link.absoluteString)
                        .accessibilityIdentifier("invite.link")
                    }
                }
                if let link {
                    Section {
                        // Neither sharing nor copying needs the terms or the
                        // network: the link is the phone's own.
                        ShareLink(
                            item: link,
                            subject: Text(InviteWords.appName),
                            message: Text(InviteWords.shareText)
                        ) {
                            Label(InviteWords.share, systemImage: "square.and.arrow.up")
                        }
                        .simultaneousGesture(TapGesture().onEnded {
                            world.trail.mark("invite: shared")
                        })
                        .accessibilityIdentifier("invite.share")
                        Button {
                            model.copy(link)
                        } label: {
                            Label(model.copied ? InviteWords.copied : InviteWords.copy, systemImage: model.copied ? "checkmark" : "doc.on.doc")
                        }
                        .accessibilityIdentifier("invite.copy")
                    }
                }
                Section {
                    TextField(InviteWords.pasteHere, text: $model.pasted)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.done)
                        .onSubmit(add)
                        .accessibilityIdentifier("invite.field")
                    Button(InviteWords.add, action: add)
                        .disabled(model.busy || model.pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("invite.add")
                } header: {
                    Text(InviteWords.haveLink)
                } footer: {
                    if let said = model.said {
                        Text(said)
                            .accessibilityIdentifier("invite.said")
                    }
                }
            }
            .navigationTitle(InviteWords.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") {
                        dismiss()
                    }
                    .accessibilityIdentifier("invite.close")
                }
            }
        }
        // The root's dialog cannot come up over a sheet: this one does,
        // and the root's stays down while the sheet is up.
        .onAppear { session.termsSheet(true) }
        .onDisappear { session.termsSheet(false) }
        .termsDialog(session, inSheet: true)
    }

    private func add() {
        Task {
            if let person = await model.accept() {
                added(person)
                dismiss()
            }
        }
    }
}

/// What the invite sheet sends and says.
@MainActor
final class InviteModel: ObservableObject {
    /// What the member pasted or typed: a whole link, or the code alone.
    @Published var pasted = ""
    /// "Copied", for two seconds after "Copy link".
    @Published private(set) var copied = false
    @Published private(set) var busy = false
    /// Why a link did nothing, in the web app's words.
    @Published private(set) var said: String?

    private let world: World
    private let session: Session
    private var copies = 0

    init(world: World, session: Session) {
        self.world = world
        self.session = session
    }

    /// The only write to the pasteboard; it is never read.
    func copy(_ link: URL) {
        UIPasteboard.general.string = link.absoluteString
        world.trail.mark("invite: copied")
        copied = true
        copies += 1
        let mine = copies
        Task {
            try? await Task.sleep(for: .seconds(2))
            if mine == copies {
                copied = false
            }
        }
    }

    /// The friend made, or nil with `said` saying why. Text that is
    /// neither a link nor a code sends nothing. The terms come first, as
    /// the API needs them; a friend already is the same answer, and the
    /// same sentence.
    func accept() async -> Person? {
        guard !busy else { return nil }
        guard let code = Invite.code(in: pasted) else {
            said = InviteWords.linkGone
            world.trail.mark("invite: not a link")
            return nil
        }
        busy = true
        defer { busy = false }
        said = nil
        // `changed`: refused for the terms although the account said they
        // were accepted; read again and asked once more.
        var changed = false
        while true {
            do {
                guard try await session.termsFirst(changed: changed) else { return nil }
            } catch {
                if FeedModel.signInEnded(error) { return nil }
                said = (error as? ApiError)?.message ?? "Try again."
                return nil
            }
            do {
                let person = try await world.backend.acceptInvite(code: code)
                world.trail.mark("invite: accepted")
                return person
            } catch {
                let refusal = error as? ApiError
                let why = refusal?.code ?? "\(refusal?.status ?? 0)"
                world.trail.mark("invite: refused (\(why))")
                if FeedModel.signInEnded(error) { return nil }
                switch refusal?.code ?? "" {
                case "terms_required" where !changed:
                    changed = true
                    continue
                case "gone":
                    said = InviteWords.linkGone
                case "own_invite":
                    said = InviteWords.linkOwn
                case "rate_limited":
                    said = InviteWords.slowDown
                default:
                    if let refusal, refusal.status != 0 {
                        said = FriendsWords.failure(refusal.message)
                    } else {
                        said = refusal?.message ?? "Try again."
                    }
                }
                return nil
            }
        }
    }
}

/// The link and the code, as the web app builds and reads them
/// (`inviteLink` and `codeIn` in web/social/friends.js); a Linux test holds
/// the two equal.
enum Invite {
    /// What a code is (`CODE` in the web app).
    static let codeRule = "^[a-z0-9]{1,32}$"
    /// Where a code is in a link (`codeIn`'s pattern).
    static let inLink = "[?&]invite=([a-z0-9]+)"

    /// The address a friend opens: the site's, as the packed app's
    /// `config.apiBase` is.
    static func link(_ code: String) -> URL? {
        URL(string: Site.origin.absoluteString + "/app.html?invite=" + code)
    }

    /// The code in what someone pasted: a whole link, or the code alone;
    /// nil for anything else.
    static func code(in text: String) -> String? {
        let pasted = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var code = pasted.lowercased()
        if let rule = try? NSRegularExpression(pattern: inLink),
           let match = rule.firstMatch(in: pasted, range: NSRange(pasted.startIndex..., in: pasted)),
           let found = Range(match.range(at: 1), in: pasted) {
            code = String(pasted[found])
        }
        return code.range(of: codeRule, options: .regularExpression) != nil ? code : nil
    }
}

/// The web app's words for the invite (web/i18n/en.json), as written
/// there; a Linux test holds them to it.
enum InviteWords {
    static let appName = "BGU Cats"
    static let title = "Invite friends"
    static let body = "Anyone who joins with your link becomes your friend automatically."
    static let note = "Invite friends to see who finds the most cats."
    static let copy = "Copy link"
    static let copied = "Copied"
    static let share = "Share…"
    static let shareText = "Find campus cats with me on BGU Cats."
    static let haveLink = "Got a link from a friend?"
    static let pasteHere = "Paste it here"
    static let add = "Add"
    static let added = "You and {name} are friends now"
    static let linkGone = "That link does not work."
    static let linkOwn = "That is your own link."
    static let slowDown = "That's enough for now. Try again later."
}
