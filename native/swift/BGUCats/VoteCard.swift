import SwiftUI
import UIKit

/// The web app's words for a vote card (`vote.*` in web/i18n/en.json),
/// held equal to them by tests/native/test_swift_app.py.
enum VoteWords {
    static let thisCat = "this cat"
    static let allNames = "All names"

    /// `vote.one`.
    static func one(_ a: String, cat: String, name: String) -> String {
        "\(a) voted to call \(cat) “\(name)”"
    }

    /// `vote.two`.
    static func two(_ a: String, _ b: String, cat: String, name: String) -> String {
        "\(a) and \(b) voted to call \(cat) “\(name)”"
    }

    /// `vote.many`: two friends by name, and how many more.
    static func many(_ a: String, _ b: String, count: Int, cat: String, name: String) -> String {
        count == 1
            ? "\(a), \(b) and \(count) other voted to call \(cat) “\(name)”"
            : "\(a), \(b) and \(count) others voted to call \(cat) “\(name)”"
    }

    /// `vote.percent`.
    static func percent(_ percent: Int) -> String {
        "\(percent)%"
    }

    /// `vote.friendsVoted`.
    static func friendsVoted(_ count: Int) -> String {
        count == 1 ? "\(count) friend voted" : "\(count) friends voted"
    }

    /// `vote.youAndFriends`.
    static func youAndFriends(_ count: Int) -> String {
        count == 1 ? "You and \(count) friend voted" : "You and \(count) friends voted"
    }

    /// `vote.label`.
    static func label(_ name: String) -> String {
        "Name vote for \(name)"
    }

    /// `gallery.open`.
    static func open(_ name: String) -> String {
        "Open \(name)"
    }

    /// Who voted for what, as `VoteCard` in web/social/feed.js says it:
    /// one, two, or two and how many more; the cat by its name, or "this
    /// cat" when the name it goes by is the one voted for ("call Mango
    /// “Mango”" says nothing). With the parts the web app sets in bold.
    static func sentence(_ vote: NameVote) -> (words: String, strong: [String]) {
        let a = vote.voters[0].shownName
        let b = vote.voters.count > 1 ? vote.voters[1].shownName : ""
        let cat = vote.catName.flatMap { $0 != vote.name ? $0 : nil } ?? thisCat
        let said = "“\(vote.name)”"
        switch vote.voters.count {
        case 1:
            return (one(a, cat: cat, name: vote.name), [a, cat, said])
        case 2:
            return (two(a, b, cat: cat, name: vote.name), [a, b, cat, said])
        default:
            return (many(a, b, count: vote.voters.count - 2, cat: cat, name: vote.name), [a, b, cat, said])
        }
    }
}

/// Friends' votes on one cat's name (the web app's `VoteCard`): the cat's
/// cover with the newest voter's face over it, which opens the cat's page;
/// who voted for what, and when; the poll's first names, each with its
/// share, its bar and the faces of the friends who chose it, the member's
/// own choice marked; and the foot, the votes and the friends who voted,
/// with "All names" to the cat's page. A tap on a name votes for it, a tap
/// on one's own choice takes the vote back (`FeedModel.choose`).
struct VoteCard: View {
    let vote: NameVote
    let world: World
    @ObservedObject var model: FeedModel

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 14) {
                head
                VStack(spacing: 8) {
                    ForEach(vote.shown) { option in
                        row(option)
                    }
                }
                foot
            }
        }
        .padding(.horizontal)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(VoteWords.label(catName))
        .accessibilityIdentifier("vote.\(vote.catId)")
    }

    private var catName: String {
        vote.catName ?? Cat.noName
    }

    private var busy: Bool {
        model.voting.contains(vote.id)
    }

    /// The cover, the sentence and when.
    private var head: some View {
        HStack(alignment: .top, spacing: 12) {
            NavigationLink(value: CatRoute(id: vote.catId)) {
                PhotoView(url: vote.cover, photos: world.photos)
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(alignment: .bottomTrailing) {
                        AvatarView(person: vote.voters[0], photos: world.photos, size: 24)
                            .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 2))
                            .offset(x: 6, y: 6)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(VoteWords.open(catName))
            .accessibilityIdentifier("vote.cat.\(vote.catId)")

            VStack(alignment: .leading, spacing: 4) {
                sentence
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("vote.words.\(vote.catId)")
                if let at = vote.createdAt {
                    Text(PostCard.age(of: at, now: world.now()))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    /// The sentence, its names in bold as on the web card.
    private var sentence: Text {
        let said = VoteWords.sentence(vote)
        var text = AttributedString(said.words)
        for part in said.strong where !part.isEmpty {
            if let range = text.range(of: part) {
                text[range].inlinePresentationIntent = .stronglyEmphasized
            }
        }
        return Text(text)
    }

    /// One name: the mark of the member's choice, the name, the friends
    /// who chose it, its share, and its bar.
    private func row(_ option: Poll.Option) -> some View {
        let share = vote.percent(option)
        let friends = vote.friends[option.nameKey] ?? []
        return Button {
            Task { await model.choose(vote, option) }
        } label: {
            VStack(spacing: 6) {
                HStack(spacing: 10) {
                    Image(systemName: option.mine ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(option.mine ? AnyShapeStyle(TintShapeStyle()) : AnyShapeStyle(HierarchicalShapeStyle.secondary))
                        .imageScale(.large)
                    Text(option.name)
                        .fontWeight(option.mine ? .semibold : .regular)
                    Spacer(minLength: 4)
                    HStack(spacing: -6) {
                        ForEach(friends.prefix(4)) { person in
                            AvatarView(person: person, photos: world.photos, size: 22)
                                .overlay(Circle().stroke(Color(.secondarySystemBackground), lineWidth: 1.5))
                        }
                    }
                    Text(VoteWords.percent(share))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: Double(share), total: 100)
                    .tint(option.mine ? Color.accentColor : Color.secondary)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(option.name), \(VoteWords.percent(share))")
        .accessibilityValue(option.mine ? "chosen" : "not chosen")
        .accessibilityAddTraits(option.mine ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("vote.option.\(option.nameKey)")
    }

    /// The votes, who voted, and the way to every name.
    private var foot: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(footWords)
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("vote.foot.\(vote.catId)")
            Spacer()
            NavigationLink(value: CatRoute(id: vote.catId)) {
                Text(VoteWords.allNames)
                    .font(.caption.weight(.semibold))
            }
            .accessibilityIdentifier("vote.all.\(vote.catId)")
        }
    }

    /// "8 votes · 4 friends voted", or "You and 4 friends voted".
    private var footWords: String {
        let others = vote.voted ? VoteWords.youAndFriends(vote.friendsVoted) : VoteWords.friendsVoted(vote.friendsVoted)
        return PollWords.votes(vote.poll.total ?? 0) + " · " + others
    }
}
