import SwiftUI

/// Someone blocked or unblocked, said to every screen that shows them: a
/// block takes their posts off the lists of posts on screen and their row
/// off the global top; an unblock has those read again.
enum People {
    static let changed = Notification.Name("bgucats.people.changed")

    enum Kind: String {
        case blocked, unblocked
    }

    /// How many unblocks this launch: a list out of sight, which may not
    /// hear the notification, reads again when it shows if this moved
    /// (`FeedModel.catchUpUnblocks`).
    private(set) static var unblocks = 0

    static func post(_ userId: String, _ kind: Kind) {
        if kind == .unblocked {
            unblocks += 1
        }
        NotificationCenter.default.post(name: changed, object: nil, userInfo: ["userId": userId, "kind": kind.rawValue])
    }

    static func read(_ note: Notification) -> (userId: String, kind: Kind)? {
        guard let userId = note.userInfo?["userId"] as? String,
              let kind = (note.userInfo?["kind"] as? String).flatMap(Kind.init(rawValue:))
        else { return nil }
        return (userId, kind)
    }
}

/// The system's confirmation before someone is blocked, the report sheet
/// with a person as its target, and a failure's words: a person's page
/// asks this way.
struct PersonDialogs: ViewModifier {
    @Binding var toBlock: Person?
    @Binding var reporting: Person?
    @Binding var note: String?
    let world: World
    let block: (Person) -> Void

    func body(content: Content) -> some View {
        content
            .alert(
                PeopleWords.fill(PeopleWords.blockTitle, ["name": toBlock?.shownName ?? ""]),
                isPresented: shown($toBlock),
                presenting: toBlock
            ) { person in
                Button(PeopleWords.blockButton, role: .destructive) {
                    block(person)
                }
                Button("Cancel", role: .cancel) {
                    world.trail.mark("block: cancelled")
                }
            } message: { _ in
                Text(PeopleWords.blockBody)
            }
            .alert("That did not work", isPresented: noteShown) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(note ?? "")
            }
            .sheet(item: $reporting) { person in
                ReportView(person: person, world: world)
            }
    }

    private func shown(_ binding: Binding<Person?>) -> Binding<Bool> {
        Binding(get: { binding.wrappedValue != nil }, set: { up in
            if !up {
                binding.wrappedValue = nil
            }
        })
    }

    private var noteShown: Binding<Bool> {
        Binding(get: { note != nil }, set: { up in
            if !up {
                note = nil
            }
        })
    }
}

extension View {
    func personDialogs(
        toBlock: Binding<Person?>,
        reporting: Binding<Person?>,
        note: Binding<String?>,
        world: World,
        block: @escaping (Person) -> Void
    ) -> some View {
        modifier(PersonDialogs(toBlock: toBlock, reporting: reporting, note: note, world: world, block: block))
    }
}

/// The web app's words for a person's page, blocking and reporting
/// (web/i18n/en.json), as written there, `{name}` and `{count}` and all; a
/// Linux test holds them to it. Two are the app's own: what blocking does
/// (`blockBody`), and the name of a person's menu for VoiceOver.
enum PeopleWords {
    static let you = "You"
    static let block = "Block"
    static let blockTitle = "Block {name}?"
    static let blockBody = "You will not see each other's posts or pages. They are not told."
    static let blockButton = "Block"
    static let report = "Report"
    static let optionsFor = "Options for {name}"
    static let generic = "Something went wrong: {message}"
    static let foundOne = "{count} cat found"
    static let foundOther = "{count} cats found"
    static let thisIsYou = "This is you"
    static let posts = "Posts"
    static let noPosts = "{name} has not posted yet."
    static let gone = "This person is not here any more."

    /// A template with its blanks filled.
    static func fill(_ template: String, _ values: [String: String]) -> String {
        values.reduce(template) { said, value in
            said.replacingOccurrences(of: "{\(value.key)}", with: value.value)
        }
    }

    /// The one or the other of a pair, with the count in it.
    static func plural(_ one: String, _ other: String, _ count: Int) -> String {
        fill(count == 1 ? one : other, ["count": "\(count)"])
    }

    /// A failure in the web app's words (`error.generic`).
    static func failure(_ message: String) -> String {
        fill(generic, ["message": message])
    }
}
