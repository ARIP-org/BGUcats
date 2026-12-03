import CoreGraphics
import SwiftUI
import UIKit

// Live recognition (the owner, 2026-12-02: "like Pokémon Go"): the member
// points the camera at a cat and a card over it says which cat the model
// thinks it is. It is CLAUDE.md's "identify a burst, not a frame": the
// cat's square is made into a vector about twice a second, the last few
// seconds of vectors are ranked together as an encounter's photos are
// (`Ranking.rank`), with the vectors of the photos already taken of this
// cat, and the cat on the card is the top of that ranking.
//
// The second version (the owner, 2026-12-03, after trying it on a cat):
// the card's accent is the guessed cat's photo, large, because people who
// do not know a cat's name know its face; no number is on it for anyone;
// and the brackets' colour says how settled the guess is (Camera.swift).
//
// The model ranks; it never decides. Right about one time in three on
// this campus, its first guess is a question the member answers: the name
// always ends in "?", and a tap on the card opens "Which cat is it?".
// There is no confidence threshold here, because none has been earned (the
// manifest ships `thresholds: null`): the one rule for showing a cat is
// that the top guess has stayed the same over the last updates. A cat the
// model does not know therefore often gets a wrong photo with its "?".
// Green brackets say the looks agree with each other, not that they are
// right.
//
// Pointing sends nothing. A vector and its frame live in this window, in
// memory, and are dropped when the cat leaves the view. Photos taken
// meanwhile, by hand or by the camera itself (Auto.swift), are the scan's
// photos as ever: sent only once the member has said which cat it is
// (ScanView).

/// The last few seconds of one cat in view: its vectors, the latest whole
/// frames, and how long the top guess has stayed the same.
struct LiveWindow {
    /// How far back the window reaches, in seconds.
    static let seconds: Double = 4
    /// And in vectors: as many as the model looks at of an encounter's
    /// photos (`Recognizer.frames`).
    static let most = 8
    /// A name needs at least this many vectors: fewer is one frame's word.
    static let least = 3
    /// And the same top guess over this many updates in a row. Stability
    /// is the only rule: no score is compared with anything.
    static let steady = 3
    /// The whole frames kept for the encounter, the most recent ones. They
    /// are half a second apart at least, as the camera makes them
    /// (`CatWatcher.liveEvery`).
    static let frames = 4

    private(set) var vectors: [[Float]] = []
    /// Each look's own first cat: who that one frame alone would name.
    private var own: [String?] = []
    private var times: [Double] = []
    private var lastBox: CGRect?
    /// The latest whole frames, oldest first.
    private(set) var kept: [CGImage] = []
    /// The top guess at the last update, and for how many updates in a row.
    private(set) var top: String?
    private(set) var held = 0

    /// One more look at the cat. A box that shares nothing with the last
    /// one is another cat, and a time that went back is another camera:
    /// the window starts again with this look alone.
    mutating func add(_ vector: [Float], own named: String?, frame: CGImage, box: CGRect, at: Double) {
        if let lastBox, let last = times.last, !lastBox.intersects(box) || at < last {
            clear()
        }
        vectors.append(vector)
        own.append(named)
        times.append(at)
        lastBox = box
        while let first = times.first, at - first > LiveWindow.seconds || times.count > LiveWindow.most {
            times.removeFirst()
            vectors.removeFirst()
            own.removeFirst()
        }
        kept.append(frame)
        if kept.count > LiveWindow.frames {
            kept.removeFirst(kept.count - LiveWindow.frames)
        }
    }

    /// The ranking over the window was made again: who is first now.
    mutating func ranked(top now: String?) {
        if let now, now == top {
            held += 1
        } else {
            top = now
            held = now == nil ? 0 : 1
        }
    }

    /// The cat to name, or nil while unsure: too few looks, or a top guess
    /// still changing between updates.
    var settled: String? {
        vectors.count >= LiveWindow.least && held >= LiveWindow.steady ? top : nil
    }

    /// How much the window's looks agree: the share of them whose own
    /// first cat is the window's. Counted from the looks themselves and
    /// compared with nothing: it says how alike the looks are, not how
    /// likely the cat is the right one.
    var agreement: Double {
        guard let top, !own.isEmpty else { return 0 }
        return Double(own.filter { $0 == top }.count) / Double(own.count)
    }

    /// The cat left, or another came: everything held of it is dropped.
    mutating func clear() {
        vectors = []
        own = []
        times = []
        lastBox = nil
        kept = []
        top = nil
        held = 0
    }
}

/// Live recognition for the Scan camera: takes the frames the camera makes
/// while a cat is in view, keeps the window, and says what the card shows.
@MainActor
final class LiveRecognition: ObservableObject {
    enum Card: Equatable {
        /// "?": no steady guess.
        case unsure
        /// The top guess, steady over the window: its photo, and its name
        /// with "?". No number goes with it.
        case named(catId: String)
    }

    /// What the member tapped on: the guess as it stood before they
    /// answered, and the frames held of the cat.
    struct Held {
        let guess: Guess?
        let frames: [UIImage]
        /// How many vectors the guess was ranked from.
        let vectors: Int
    }

    @Published private(set) var card: Card = .unsure
    /// How much the window's looks agree, 0 to 1 (`LiveWindow.agreement`):
    /// what the brackets' stroke grows with. Not a chance of being right.
    @Published private(set) var agreement: Double = 0
    private var window = LiveWindow()
    private var guess: Guess?
    /// How many vectors of photos already taken the guess was ranked
    /// with, beside the window's.
    private var beside = 0
    private var running = false
    /// Counts the windows: a vector that comes back after its window was
    /// cleared belongs to none.
    private var run = 0
    /// Vectors made since the start, for the trail.
    private var made = 0

    func start(trail: Trail) {
        guard !running else { return }
        running = true
        made = 0
        trail.mark("live: started")
    }

    func stop(trail: Trail) {
        guard running else { return }
        running = false
        trail.mark("live: stopped, \(made) vectors")
        lost()
    }

    /// One live frame: the model looks at the cat's square, the window
    /// takes its vector and the whole frame, and the ranking is made
    /// again over the window and the photos already taken of this cat
    /// (`taken`: their vectors, as `Recognizer.look` made them), so the
    /// guess gets better as the member walks around the cat. Called for
    /// one frame at a time (`CameraModel.startLive`). Answers with the
    /// frame's vector, for whoever else weighs the frame (Auto.swift).
    @discardableResult
    func saw(_ frame: LiveFrame, recognizer: Recognizer, cats: Set<String>, taken: [String] = []) async -> [Float]? {
        guard running else { return nil }
        let run = self.run
        guard let vector = await recognizer.glance(frame) else { return nil }
        // Stopped, or the cat left, while the model looked.
        guard running, run == self.run else { return nil }
        let first = recognizer.rank([vector], cats: cats)?.ranked.first?.catId
        window.add(vector, own: first, frame: frame.whole, box: frame.box, at: frame.at)
        made += 1
        let photos = recognizer.seen(taken)
        beside = photos.count
        guess = recognizer.rank(window.vectors + photos, cats: cats)
        window.ranked(top: guess?.ranked.first?.catId)
        show()
        return vector
    }

    /// The cat left the view: its vectors and frames are dropped.
    func lost() {
        run += 1
        window.clear()
        guess = nil
        beside = 0
        show()
    }

    /// The card was tapped: the guess as it stands, made before the member
    /// says anything, and the frames, handed over in memory. The window
    /// starts again.
    func take() -> Held {
        let held = Held(guess: guess, frames: window.kept.map { UIImage(cgImage: $0) }, vectors: window.vectors.count + beside)
        lost()
        return held
    }

    private func show() {
        var now = Card.unsure
        if let catId = window.settled, let entry = guess?.ranked.first, entry.catId == catId {
            now = .named(catId: catId)
        }
        if card != now {
            card = now
        }
        let agreed = window.agreement
        if agreement != agreed {
            agreement = agreed
        }
    }
}

/// The card over the cat. Its accent is the guessed cat's photo, large:
/// people who do not know a cat's name know its face (the owner,
/// 2026-12-03). Under it, small, the name, always with its question mark,
/// and how often the cat was met. While unsure it is the same card with a
/// cat's outline where the photo will be, so it never changes size when a
/// guess comes. No number is on it for anyone: an admin reads the
/// similarity in "Which cat is it?", which a tap opens.
struct LiveCard: View {
    /// The cat guessed; nil while unsure.
    let cat: Cat?
    /// How many separate encounters the model has of it ("met N×").
    let met: Int
    let photos: Photos
    let tap: () -> Void

    /// The photo's side, in points, and the glass around it.
    static let side: CGFloat = 96
    static let pad: CGFloat = 8
    /// The card's size before it has been measured.
    static let about = CGSize(width: side + 2 * pad, height: side + 2 * pad + 44)

    /// What the card says: never a name without its question mark.
    static func words(_ name: String?) -> String {
        name.map { "\($0)?" } ?? "?"
    }

    /// Under the name: how often the cat was met.
    static func times(_ met: Int) -> String {
        "met \(met)×"
    }

    /// Read aloud: "Maybe Guju, met once", or "A cat, not known yet".
    static func spoken(_ name: String?, guessed: Bool, met: Int) -> String {
        guard guessed else { return "A cat, not known yet" }
        let who = name.map { "Maybe \($0)" } ?? "Maybe a cat with no name yet"
        switch met {
        case 0: return who
        case 1: return "\(who), met once"
        case 2: return "\(who), met twice"
        default: return "\(who), met \(met) times"
        }
    }

    /// Where the card's middle goes: just above the cat's box, inside the
    /// space left between the controls at the top (`top`, from the
    /// screen's top edge) and the shutter's row with whatever is over it
    /// (`bottom`, from the bottom edge), and inside the screen's sides;
    /// above the resting brackets when there is no box (the drawn
    /// camera). With less room than the card is tall it keeps to the top.
    static func place(over frame: CGRect?, in size: CGSize, card: CGSize, top: CGFloat, bottom: CGFloat) -> CGPoint {
        let resting = CGRect(
            x: (size.width - CatBrackets.resting.width) / 2,
            y: (size.height - CatBrackets.resting.height) / 2,
            width: CatBrackets.resting.width,
            height: CatBrackets.resting.height
        )
        let box = frame ?? resting
        let side = min(card.width / 2 + 12, size.width / 2)
        let x = min(max(box.midX, side), size.width - side)
        let highest = top + card.height / 2
        let lowest = max(highest, size.height - bottom - card.height / 2)
        let y = min(max(box.minY - CatBrackets.margin - 8 - card.height / 2, highest), lowest)
        return CGPoint(x: x, y: y)
    }

    var body: some View {
        Button(action: tap) {
            VStack(spacing: 6) {
                ZStack {
                    Color.white.opacity(0.14)
                    Image(systemName: "cat.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(Color.white.opacity(0.7))
                        .opacity(pictured == nil ? 1 : 0)
                    if let pictured {
                        PhotoView(url: pictured.coverMedium ?? pictured.cover, photos: photos, preview: pictured.cover)
                            .id(pictured.id)
                            .transition(.opacity)
                    }
                }
                .frame(width: LiveCard.side, height: LiveCard.side)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                Text(LiveCard.words(cat?.name))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                // Always there, so the card keeps its height: unseen while
                // there is nothing to say.
                Text(LiveCard.times(max(met, 1)))
                    .font(.caption2)
                    .monospacedDigit()
                    .lineLimit(1)
                    .opacity(cat != nil && met > 0 ? 0.85 : 0)
            }
            .foregroundStyle(.white)
            .frame(width: LiveCard.side)
            .padding(LiveCard.pad)
        }
        .glassEffect(.clear.interactive(), in: .rect(cornerRadius: 26))
        .animation(.easeInOut(duration: 0.25), value: cat?.id)
        .accessibilityLabel(LiveCard.spoken(cat?.name, guessed: cat != nil, met: met))
        .accessibilityHint("Say which cat it is")
        .accessibilityIdentifier("scan.live")
    }

    /// The cat whose photo is shown: the one guessed, when it has a photo.
    private var pictured: Cat? {
        guard let cat, cat.cover != nil || cat.coverMedium != nil else { return nil }
        return cat
    }
}
