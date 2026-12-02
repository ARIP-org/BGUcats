import CoreGraphics
import SwiftUI
import UIKit

// Live recognition (the owner, 2026-12-02: "like Pokémon Go"): the member
// points the camera at a cat and a chip over it says which cat the model
// thinks it is. It is CLAUDE.md's "identify a burst, not a frame": the
// cat's square is made into a vector about twice a second, the last few
// seconds of vectors are ranked together as an encounter's photos are
// (`Ranking.rank`), and the name on the chip is the top of that ranking.
//
// The model ranks; it never decides. Right about one time in three on
// this campus, its first guess is a question the member answers: the chip
// always ends in "?", and a tap on it opens "Which cat is it?". There is
// no confidence threshold here, because none has been earned (the
// manifest ships `thresholds: null`): the one rule for showing a name is
// that the top guess has stayed the same over the last updates. A cat the
// model does not know therefore often gets a wrong name with its "?".
//
// Pointing sends nothing. A vector and its frame live in this window, in
// memory, and are dropped when the cat leaves the view. Only when the
// member has tapped the chip and said which cat it is do the last frames
// become the encounter's photos (ScanView).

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
    mutating func add(_ vector: [Float], frame: CGImage, box: CGRect, at: Double) {
        if let lastBox, let last = times.last, !lastBox.intersects(box) || at < last {
            clear()
        }
        vectors.append(vector)
        times.append(at)
        lastBox = box
        while let first = times.first, at - first > LiveWindow.seconds || times.count > LiveWindow.most {
            times.removeFirst()
            vectors.removeFirst()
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

    /// The cat left, or another came: everything held of it is dropped.
    mutating func clear() {
        vectors = []
        times = []
        lastBox = nil
        kept = []
        top = nil
        held = 0
    }
}

/// Live recognition for the Scan camera: takes the frames the camera makes
/// while a cat is in view, keeps the window, and says what the chip shows.
@MainActor
final class LiveRecognition: ObservableObject {
    enum Chip: Equatable {
        /// "?": no steady guess.
        case unsure
        /// "{name}?": the top guess, steady over the window. The score is
        /// its similarity, for an admin's eyes, in hundredths.
        case named(catId: String, score: Double)
    }

    /// What the member tapped on: the guess as it stood before they
    /// answered, and the frames held of the cat.
    struct Held {
        let guess: Guess?
        let frames: [UIImage]
        /// How many vectors the guess was ranked from.
        let vectors: Int
    }

    @Published private(set) var chip: Chip = .unsure
    private var window = LiveWindow()
    private var guess: Guess?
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
    /// takes its vector and the whole frame, and the ranking over the
    /// window is made again. Called for one frame at a time
    /// (`CameraModel.startLive`).
    func saw(_ frame: LiveFrame, recognizer: Recognizer, cats: Set<String>) async {
        guard running else { return }
        let run = self.run
        guard let vector = await recognizer.glance(frame) else { return }
        // Stopped, or the cat left, while the model looked.
        guard running, run == self.run else { return }
        window.add(vector, frame: frame.whole, box: frame.box, at: frame.at)
        made += 1
        guess = recognizer.rank(window.vectors, cats: cats)
        window.ranked(top: guess?.ranked.first?.catId)
        show()
    }

    /// The cat left the view: its vectors and frames are dropped.
    func lost() {
        run += 1
        window.clear()
        guess = nil
        show()
    }

    /// The chip was tapped: the guess as it stands, made before the member
    /// says anything, and the frames, handed over in memory. The window
    /// starts again.
    func take() -> Held {
        let held = Held(guess: guess, frames: window.kept.map { UIImage(cgImage: $0) }, vectors: window.vectors.count)
        lost()
        return held
    }

    private func show() {
        var now = Chip.unsure
        if let catId = window.settled, let entry = guess?.ranked.first, entry.catId == catId {
            now = .named(catId: catId, score: (entry.score * 100).rounded() / 100)
        }
        if chip != now {
            chip = now
        }
    }
}

/// The chip over the cat: "?" while unsure, or the top guess's name, always
/// with its question mark, its cover and how often it was met. A tap opens
/// "Which cat is it?".
struct LiveChip: View {
    /// The cat guessed; nil while unsure.
    let cat: Cat?
    /// How many separate encounters the model has of it ("met N×").
    let met: Int
    /// The similarity, on an admin's phone only, as the desk shows it.
    let score: Double?
    let photos: Photos
    let tap: () -> Void

    /// What the chip says: never a name without its question mark.
    static func words(_ name: String?) -> String {
        name.map { "\($0)?" } ?? "?"
    }

    /// Where the chip's middle goes: just above the cat's box, kept clear
    /// of the controls at the top and the bottom; above the resting
    /// brackets when there is no box (the drawn camera).
    static func place(over frame: CGRect?, in size: CGSize) -> CGPoint {
        let resting = CGRect(
            x: (size.width - CatBrackets.resting.width) / 2,
            y: (size.height - CatBrackets.resting.height) / 2,
            width: CatBrackets.resting.width,
            height: CatBrackets.resting.height
        )
        let box = frame ?? resting
        let side = min(110, size.width / 2)
        let x = min(max(box.midX, side), size.width - side)
        let highest: CGFloat = 132
        let lowest = max(highest, size.height - 280)
        let y = min(max(box.minY - CatBrackets.margin - 30, highest), lowest)
        return CGPoint(x: x, y: y)
    }

    var body: some View {
        Button(action: tap) {
            HStack(spacing: 8) {
                if let cat {
                    PhotoView(url: cat.cover, photos: photos)
                        .frame(width: 30, height: 30)
                        .clipShape(Circle())
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(LiveChip.words(cat?.name))
                        .font(.headline)
                        .lineLimit(1)
                    if cat != nil, let line {
                        Text(line)
                            .font(.caption2)
                            .monospacedDigit()
                            .opacity(0.85)
                    }
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(minWidth: 48, minHeight: 44)
        }
        .glassEffect(.clear.interactive(), in: .capsule)
        .accessibilityLabel(cat?.name.map { "Maybe \($0)" } ?? "A cat")
        .accessibilityHint("Say which cat it is")
        .accessibilityIdentifier("scan.live")
    }

    /// Under the name: how often it was met, and for an admin how close.
    private var line: String? {
        var parts: [String] = []
        if met > 0 {
            parts.append("met \(met)×")
        }
        if let score {
            parts.append(String(format: "%.2f", score))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
