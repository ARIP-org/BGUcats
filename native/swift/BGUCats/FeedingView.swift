import SwiftUI

/// Feeding (B7c; the web app's `FedCard` and `FeedingSheet` in
/// web/social/feeding.js, and its words): on a cat's page, when the cat
/// was last fed, as people logged it, and "I fed this cat", which opens a
/// sheet that logs it (`POST /cats/{catId}/feedings`). The campus has set
/// feeding spots; a log may name one. Nothing of it with the account's
/// `feeding` flag off.

/// The web app's words (web/i18n/en.json, `fed.*`), in English.
enum FeedingWords {
    static let title = "Feeding"
    static let lastNow = "Last fed just now"
    static let never = "No feeding logged yet"
    static let by = "Logged by people using the app"
    static let log = "I fed this cat"
    static let lead = "Log food or water you left out, so everyone can see when this cat last ate."
    static let whereTo = "Where?"
    /// `scan.optional`, after "Where?" as the web app's legend has it.
    static let optional = "· optional"
    static let send = "Log feeding"
    static let tooSoon = "You logged a feeding for this cat a short while ago."
    static let enoughToday = "That's enough feedings logged for today."

    static func last(_ when: String) -> String {
        "Last fed \(when)"
    }

    static func ask(_ name: String) -> String {
        "You fed \(name)?"
    }

    static func done(_ name: String) -> String {
        "Thanks! \(name)'s feeding is logged."
    }

    /// `error.generic`.
    static func failed(_ message: String) -> String {
        "Something went wrong: \(message)"
    }

    /// "Last fed 3 hr. ago". The first minute has its own words: the app's
    /// "Just now" is a line of its own, not the end of a sentence.
    static func lastFed(_ at: Date?, now: Date) -> String {
        guard let at else { return never }
        return abs(at.timeIntervalSince(now)) < 60 ? lastNow : last(PostCard.age(of: at, now: now))
    }
}

/// The card on a cat's page, under About: when the cat was last fed, who
/// logs it, and the button. The app's own, not in the design (the owner:
/// what the app has and the design lacks is added), so it is drawn as the
/// design's content is: solid, with a large glass button. Nothing at all
/// with the `feeding` flag off.
struct FedCard: View {
    @ObservedObject var session: Session
    let cat: Cat
    let now: Date
    /// "Thanks! …", once a feeding from this page went.
    let thanks: String?
    let open: () -> Void

    var body: some View {
        if session.me?.feeding == true {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "fork.knife")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(FeedingWords.lastFed(cat.lastFedAt, now: now))
                            .font(.subheadline.weight(.semibold))
                            .accessibilityIdentifier("cat.fed.last")
                        if cat.lastFedAt != nil {
                            Text(FeedingWords.by)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("cat.fed.by")
                        }
                    }
                }
                Button(action: open) {
                    Label(FeedingWords.log, systemImage: "plus")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .controlSize(.large)
                .accessibilityLabel(FeedingWords.log)
                .accessibilityIdentifier("cat.fed.log")
                if let thanks {
                    Label(thanks, systemImage: "checkmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.green)
                        // One element that says the sentence: left
                        // alone, the checkmark is its own element
                        // first, read as "Selected".
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(thanks)
                        .accessibilityIdentifier("cat.fed.thanks")
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 24))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(FeedingWords.title)
            .accessibilityIdentifier("cat.fed")
        }
    }
}

/// "You fed {name}?": the lead, "Where?" (the campus's feeding spots, those
/// of the cat's own place first, at most one chosen, a second tap taking
/// it back; no spots known, no "Where?"), Cancel and "Log feeding". The
/// terms come first, as before any write. A refusal is said in the sheet,
/// which stays, and the page changes nothing.
struct FeedingSheet: View {
    let world: World
    let session: Session
    let cat: Cat
    let name: String
    /// The cat's new "last fed", once the server took the feeding.
    let fed: (Date) -> Void
    @Environment(\.dismiss) private var dismiss

    /// Made once, when the sheet opens: sending again is the same feeding.
    @State private var feedingId = Ulid.make()
    @State private var spot: String?
    @State private var sending = false
    @State private var said: String?

    private var spots: [Campus.Spot] {
        Campus.spots(near: cat.regionId)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(FeedingWords.lead)
                        .accessibilityIdentifier("feeding.lead")
                }
                if !spots.isEmpty {
                    Section {
                        ForEach(spots) { each in
                            Button {
                                spot = spot == each.id ? nil : each.id
                            } label: {
                                HStack {
                                    Text(each.name)
                                        .foregroundStyle(Color.primary)
                                    Spacer()
                                    if spot == each.id {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                            }
                            .accessibilityIdentifier("feeding.spot.\(each.id)")
                            .accessibilityValue(spot == each.id ? "chosen" : "not chosen")
                            .accessibilityAddTraits(spot == each.id ? .isSelected : [])
                        }
                    } header: {
                        Text("\(FeedingWords.whereTo) \(FeedingWords.optional)")
                            .textCase(nil)
                            .accessibilityIdentifier("feeding.where")
                    }
                }
                if let said {
                    Section {
                        Label(said, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                            // One element that says the sentence, as the
                            // thanks: left alone, the warning sign is its
                            // own element first and takes the identifier.
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(said)
                            .accessibilityIdentifier("feeding.said")
                    }
                }
            }
            .disabled(sending)
            .navigationTitle(FeedingWords.ask(name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("feeding.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    if sending {
                        ProgressView()
                    } else {
                        Button(FeedingWords.send) {
                            Task { await send() }
                        }
                        .accessibilityIdentifier("feeding.send")
                    }
                }
            }
        }
        // The root's dialog cannot come up over a sheet: this one does,
        // and the root's stays down while the sheet is up.
        .onAppear { session.termsSheet(true) }
        .onDisappear { session.termsSheet(false) }
        .termsDialog(session, inSheet: true)
    }

    /// The terms first; then the feeding, with the id made when the sheet
    /// opened. The trail says what happened, never who, which cat or
    /// which spot.
    private func send() async {
        guard !sending else { return }
        sending = true
        defer { sending = false }
        said = nil
        // `changed`: refused for the terms although the account said they
        // were accepted; read again and asked once more.
        var changed = false
        while true {
            do {
                guard try await session.termsFirst(changed: changed) else { return }
            } catch {
                if FeedModel.signInEnded(error) {
                    dismiss()
                    return
                }
                said = (error as? ApiError)?.message ?? "Try again."
                return
            }
            do {
                let at = try await world.backend.logFeeding(catId: cat.id, FeedingBody(feedingId: feedingId, spotId: spot))
                world.trail.mark("feeding: logged")
                fed(at ?? world.now())
                dismiss()
                return
            } catch {
                let refusal = error as? ApiError
                let why = refusal?.code ?? "\(refusal?.status ?? 0)"
                world.trail.mark("feeding: refused (\(why))")
                if FeedModel.signInEnded(error) {
                    // The session puts the sign-in screen up.
                    dismiss()
                    return
                }
                switch refusal?.code ?? "" {
                case "terms_required" where !changed:
                    changed = true
                    continue
                case "too_soon":
                    said = FeedingWords.tooSoon
                case "rate_limited":
                    said = FeedingWords.enoughToday
                default:
                    if let refusal, refusal.status != 0 {
                        said = FeedingWords.failed(refusal.message)
                    } else {
                        said = refusal?.message ?? "Try again."
                    }
                }
                return
            }
        }
    }
}
