import PhotosUI
import SwiftUI
import UIKit

// The screens of Scan after "Ready" (docs/ui-v4-spec.md, §13 to §16):
// "Which cat is it?", "Browse all", "New cat", the cat met, and the post.
// What they do with what is said is ScanView's; these only show it.

/// "Which cat is it?" (§13): a sheet over the photo, the model's three
/// closest by name, the best one chosen first; "New cat" and "Browse all";
/// and "Meet", named after the cat chosen. With no guess (no model, or none
/// past the line) nothing is chosen and the member browses. A model that
/// waits for Low Data Mode to be off says so, with "Download now".
struct WhichCatSheet: View {
    let world: World
    let cats: [Cat]
    let failed: String?
    let guess: Guess?
    let guessing: Bool
    let admin: Bool
    @Binding var selected: String?
    let meet: (Cat) -> Void
    let newCat: (ScanFlow.Proposal) -> Void
    let retry: () -> Void
    /// The model's size while its download waits for Low Data Mode to be
    /// off (`Recognizer.waitingDownload`); nil otherwise.
    let waiting: Int?
    /// "Download now": the model over Low Data Mode, this once.
    let download: () -> Void
    /// The primary button's word: "Meet" in Scan, "Choose" for a new post.
    var verb = "Meet"
    @State private var browsing = false
    @State private var naming = false

    var body: some View {
        VStack(spacing: 16) {
            Text("Which cat is it?")
                .font(.headline)
                .padding(.top, 22)
            if guessing {
                HStack(spacing: 10) {
                    ForEach(0..<3, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 20)
                            .fill(Color(.tertiarySystemFill))
                            .aspectRatio(0.9, contentMode: .fit)
                    }
                }
                .overlay { ProgressView() }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Looking at the photos")
                .accessibilityIdentifier("which.guessing")
            } else if !candidates.isEmpty {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(Array(candidates.enumerated()), id: \.element.cat.id) { number, entry in
                        candidate(entry.cat, score: entry.score, number: number)
                    }
                }
            } else if let failed {
                VStack(spacing: 8) {
                    Text(failed)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Try again", action: retry)
                        .buttonStyle(.glass)
                }
            } else if let waiting {
                // No guess, and why: the model is not on this phone yet
                // and the phone saves its data. Asked once: once it is
                // downloaded it is kept.
                VStack(spacing: 8) {
                    Text("Guesses need a one-time \(WhichCatSheet.megabytes(waiting)) download, and this phone is in Low Data Mode.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("which.low-data")
                    Button(action: download) {
                        Label("Download now", systemImage: "arrow.down.circle")
                    }
                    .buttonStyle(.glass)
                    .tint(.orange)
                    .accessibilityLabel("Download now, \(WhichCatSheet.megabytes(waiting))")
                    .accessibilityIdentifier("which.download")
                }
            }
            HStack(spacing: 12) {
                Button {
                    naming = true
                } label: {
                    Label("New cat", systemImage: "plus")
                        .frame(maxWidth: .infinity)
                }
                .accessibilityIdentifier("which.new")
                Button {
                    browsing = true
                } label: {
                    Label("Browse all", systemImage: "square.grid.2x2.fill")
                        .frame(maxWidth: .infinity)
                }
                .accessibilityIdentifier("which.browse")
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            Button {
                if let cat = chosen {
                    meet(cat)
                }
            } label: {
                Text(chosen.map { "\(verb) \($0.shownName)" } ?? "Choose a cat")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .tint(.orange)
            .controlSize(.large)
            .disabled(chosen == nil)
            .accessibilityIdentifier("scan.meet")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .sheet(isPresented: $browsing) {
            BrowseAllSheet(world: world, cats: cats) { cat in
                browsing = false
                selected = cat.id
                world.trail.mark("scan: chose from every cat")
                meet(cat)
            }
            .presentationDetents([.large])
        }
        .sheet(isPresented: $naming) {
            NewCatSheet { proposal in
                naming = false
                newCat(proposal)
            }
            .presentationDetents([.large])
        }
    }

    private struct Candidate {
        let cat: Cat
        let score: Double
    }

    /// The guess's first cats that the list has.
    private var candidates: [Candidate] {
        guard let guess else { return [] }
        return guess.shownIds.compactMap { catId in
            guard let cat = cats.first(where: { $0.id == catId }) else { return nil }
            return Candidate(cat: cat, score: guess.ranked.first { $0.catId == catId }?.score ?? 0)
        }
    }

    private var chosen: Cat? {
        selected.flatMap { id in cats.first { $0.id == id } }
    }

    /// A download's size as the sheet says it, in whole megabytes, as the
    /// trail counts them: "27 MB".
    static func megabytes(_ bytes: Int) -> String {
        "\(max(1, Int((Double(bytes) / 1_048_576).rounded()))) MB"
    }

    private func candidate(_ cat: Cat, score: Double, number: Int) -> some View {
        let isChosen = selected == cat.id
        return Button {
            selected = cat.id
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                PhotoView(url: cat.coverMedium ?? cat.cover, photos: world.photos)
                    .aspectRatio(0.9, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .overlay {
                        RoundedRectangle(cornerRadius: 20)
                            .strokeBorder(isChosen ? Color.orange : .clear, lineWidth: 3)
                    }
                    .overlay(alignment: .topTrailing) {
                        if isChosen {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.title2)
                                .foregroundStyle(.white, .orange)
                                .padding(6)
                        }
                    }
                    .overlay(alignment: .bottomLeading) {
                        if number == 0 {
                            Text(admin ? String(format: "Best match · %.2f", score) : "Best match")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .glassEffect(.regular, in: .capsule)
                                .padding(6)
                        }
                    }
                Text(cat.shownName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isChosen ? Color.orange : .primary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(number == 0 ? "\(cat.shownName), best match" : cat.shownName)
        .accessibilityValue(isChosen ? "chosen" : "")
        .accessibilityIdentifier("scan.candidate.\(number + 1)")
    }
}

/// "Browse all" (§15): every cat, a search, three columns of photos with
/// the name alone.
struct BrowseAllSheet: View {
    let world: World
    let cats: [Cat]
    let pick: (Cat) -> Void
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .frame(width: 44, height: 44)
                }
                .glassEffect(.regular.interactive(), in: .circle)
                .accessibilityLabel("Close")
                .accessibilityIdentifier("browse.close")
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search cats", text: $search)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("browse.search")
                }
                .padding(.horizontal, 14)
                .frame(height: 44)
                .glassEffect(.regular, in: .capsule)
            }
            .padding(.top, 16)
            ScrollView {
                LazyVGrid(columns: BrowseAllSheet.columns, spacing: 16) {
                    ForEach(shown) { cat in
                        Button {
                            pick(cat)
                        } label: {
                            VStack(spacing: 6) {
                                PhotoView(url: cat.cover, photos: world.photos)
                                    .aspectRatio(1, contentMode: .fit)
                                    .clipShape(RoundedRectangle(cornerRadius: 22))
                                Text(cat.shownName)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(cat.shownName)
                        .accessibilityIdentifier("browse.\(cat.id)")
                    }
                }
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .padding(.horizontal, 16)
    }

    private var shown: [Cat] {
        let words = search.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return cats }
        return cats.filter { ($0.name ?? "").localizedCaseInsensitiveContains(words) }
    }
}

/// "New cat" (§15), a whole page (the owner, 2026-12-02: not a name
/// alone): everything a new cat's proposal holds, each answer optional,
/// the name to suggest first, then its coat, where it hangs out and what
/// else is true of it; and "Add cat". It is what an admin reads to tell
/// the cat from the others.
struct NewCatSheet: View {
    let add: (ScanFlow.Proposal) -> Void
    @State private var proposal = ScanFlow.Proposal()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name idea · optional", text: nameIdea, prompt: Text("e.g. Hummus"))
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .accessibilityLabel("Name idea · optional")
                        .accessibilityIdentifier("new.name")
                } header: {
                    Text("Suggest a name")
                } footer: {
                    Text("It becomes the first option of the cat's name poll.")
                }
                Section {
                    TextField("About · optional", text: about, prompt: Text("What is it like? Where do you see it?"), axis: .vertical)
                        .lineLimit(3...8)
                        .accessibilityLabel("About · optional")
                        .accessibilityIdentifier("new.about")
                } header: {
                    Text("About")
                } footer: {
                    Text("It becomes the cat's description on its page.")
                }
                Section {
                    Picker("Coat", selection: $proposal.coat) {
                        Text("Not said").tag(String?.none)
                        ForEach(Campus.coats) { choice in
                            Text(choice.name).tag(Optional(choice.id))
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("new.coat")
                    Picker("Where does it hang out?", selection: $proposal.regionId) {
                        Text("Not said").tag(String?.none)
                        ForEach(Campus.places + [Campus.elsewhere]) { choice in
                            Text(choice.name).tag(Optional(choice.id))
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("new.where")
                } header: {
                    Text("Its look and its place")
                }
                Section {
                    ForEach(Campus.traits) { trait in
                        let chosen = proposal.traits.contains(trait.id)
                        Button {
                            toggle(trait.id)
                        } label: {
                            HStack {
                                Text(trait.name)
                                    .foregroundStyle(.primary)
                                Spacer()
                                if chosen {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.orange)
                                        .accessibilityHidden(true)
                                }
                            }
                        }
                        .accessibilityValue(chosen ? "chosen" : "not chosen")
                        .accessibilityIdentifier("new.trait.\(trait.id)")
                    }
                } header: {
                    Text("Anything else?")
                } footer: {
                    Text("An admin looks at every new cat before anyone else sees it.")
                }
            }
            .navigationTitle("New cat")
            .navigationBarTitleDisplayMode(.inline)
            .tint(.orange)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") {
                        dismiss()
                    }
                    .accessibilityIdentifier("new.close")
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    add(proposal)
                } label: {
                    Text("Add cat")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .tint(.orange)
                .controlSize(.large)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                .accessibilityIdentifier("new.add")
            }
        }
    }

    private var nameIdea: Binding<String> {
        Binding(get: { proposal.nameIdea }, set: { now in
            proposal.nameIdea = ScanFlow.cut(now, to: ScanFlow.nameLimit)
        })
    }

    /// Cut to what the server takes, as the name idea is.
    private var about: Binding<String> {
        Binding(get: { proposal.about ?? "" }, set: { now in
            let kept = ScanFlow.cut(now, to: ScanFlow.aboutLimit)
            proposal.about = kept.isEmpty ? nil : kept
        })
    }

    private func toggle(_ trait: String) {
        if proposal.traits.contains(trait) {
            proposal.traits.removeAll { $0 == trait }
        } else {
            // In the server's order, as it keeps them.
            let chosen = Set(proposal.traits + [trait])
            proposal.traits = Campus.traits.map(\.id).filter { chosen.contains($0) }
        }
    }
}

/// The cat met (§14): the photo just taken as the hero, the cat's name and
/// its likes and grade, what is known of it, and the member first among
/// those who met it, "Just now". The meeting counts with "Done", with no
/// post; "Post" goes on to the post. Back is "not this cat".
///
/// A cat met for the first time opens with the unlock over the page
/// (Unlock.swift) until it is tapped away; a cat met before says "Met again
/// · 3×" in the toast, its paw bounced once, and a badge that meeting earns
/// comes as a toast after it. Display only: nothing more is sent.
struct MetScreen: View {
    let world: World
    let session: Session
    @ObservedObject var outbox: Outbox
    @ObservedObject var recognizer: Recognizer
    let hero: UIImage?
    let detail: CatDetail?
    let admin: Bool
    let back: () -> Void
    let done: () -> Void
    let post: () -> Void
    let openCase: () -> Void
    /// What saying this cat was for the member, as the phone told it.
    let meeting: Meeting
    /// The unlock still to be tapped away; ScanView's, so the post and back
    /// do not play it again.
    @Binding var unlock: Unlock?
    @State private var toast = true
    @State private var showsMap = false
    /// A badge a meeting again earned, said once the toast has gone.
    @State private var award: String?
    /// The toast's paw, bounced once for a meeting again.
    @State private var bounce = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                top
                if let detail {
                    about(detail)
                } else if outbox.flow?.proposal != nil {
                    Text("An admin looks at every new cat before anyone else sees it.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 24))
                        .padding(.horizontal, 16)
                        .accessibilityIdentifier("met.new")
                }
                metBy
                status
                if session.me?.mayOpenCase == true, outbox.flow != nil {
                    Button(action: openCase) {
                        Label(CasesWords.line, systemImage: "cross.case")
                            .font(.subheadline)
                    }
                    .buttonStyle(.borderless)
                    .tint(.red)
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
                    .accessibilityIdentifier("scan.case")
                }
            }
            .padding(.bottom, 120)
        }
        .scrollEdgeEffectStyle(.soft, for: .bottom)
        .ignoresSafeArea(edges: .top)
        .overlay(alignment: .top) {
            HStack {
                circle("chevron.left", label: "Not this cat", id: "met.back", action: back)
                Spacer()
                if toast {
                    Label(againTimes.map(UnlockWords.again) ?? UnlockWords.met, systemImage: "pawprint.fill")
                        .font(.subheadline.weight(.semibold))
                        .symbolEffect(.bounce, value: bounce)
                        .padding(.horizontal, 14)
                        .frame(height: 44)
                        .glassEffect(.regular, in: .capsule)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        // One element, its words as its label: a Label's
                        // identifier would reach its symbol too.
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(againTimes.map(UnlockWords.againSpoken) ?? UnlockWords.met)
                        .accessibilityIdentifier("met.toast")
                } else if let award {
                    Label(UnlockWords.achievement(award), systemImage: "trophy.fill")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, 14)
                        .frame(height: 44)
                        .glassEffect(.regular, in: .capsule)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(UnlockWords.achievement(award))
                        .accessibilityIdentifier("met.achievement")
                }
                Spacer()
                if detail?.cat.regionId != nil {
                    circle("map.fill", label: "Map", id: "met.map") {
                        showsMap = true
                    }
                } else {
                    Color.clear.frame(width: 44, height: 44)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 12) {
                Button(action: done) {
                    Text("Done")
                        .font(.headline)
                        .frame(width: 96)
                }
                .buttonStyle(.glass)
                .controlSize(.large)
                .accessibilityIdentifier("met.done")
                Button(action: post) {
                    Label("Post", systemImage: "plus")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .tint(.orange)
                .controlSize(.large)
                .accessibilityIdentifier("met.post")
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
        // A first meeting: the unlock over everything, until tapped away.
        .overlay {
            if let unlock {
                UnlockView(unlock: unlock, photos: world.photos) {
                    world.trail.mark("unlock: closed")
                    withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .easeOut(duration: 0.3)) {
                        self.unlock = nil
                    }
                }
                .transition(.opacity)
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: bounce)
        .sheet(isPresented: $showsMap) {
            NavigationStack {
                MapView(world: world, session: session, catId: detail?.cat.id)
            }
        }
        .task {
            if let unlock {
                world.trail.mark("unlock: shown, \(unlock.earned.count) earned")
            } else if againTimes != nil {
                world.trail.mark("unlock: met again")
                // The small touch: the paw bounces, the phone taps lightly.
                if !reduceMotion {
                    bounce += 1
                }
            }
            try? await Task.sleep(for: .seconds(againTimes == nil ? 2 : 2.5))
            withAnimation(.easeOut(duration: 0.3)) {
                toast = false
            }
            // A badge this meeting again earned, once the toast has gone.
            guard againTimes != nil, case .again(_, _, let earned) = meeting,
                  let badge = earned.compactMap({ AchievementsWords.badge($0)?.name }).first
            else { return }
            world.trail.mark("unlock: an achievement")
            withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.86)) {
                award = badge
            }
            try? await Task.sleep(for: .seconds(3))
            withAnimation(.easeOut(duration: 0.3)) {
                award = nil
            }
        }
    }

    /// How many times with this one, when the member met this cat before:
    /// the meeting the phone told, for the cat said now.
    private var againTimes: Int? {
        guard case .again(let catId, let times, _) = meeting, catId == outbox.flow?.catId else { return nil }
        return times
    }

    private var name: String {
        if let proposal = outbox.flow?.proposal {
            return proposal.name ?? "New cat"
        }
        return detail?.cat.shownName ?? outbox.flow?.catName ?? Cat.noName
    }

    /// The photo is an overlay on a colour of the page's width: a photo
    /// scaled to fill on its own is as wide as it is scaled, and it made
    /// the whole page wider than the phone (the reviewer, from the walk's
    /// pictures, #233).
    private var top: some View {
        ZStack(alignment: .bottomLeading) {
            Color(.secondarySystemBackground)
                .frame(maxWidth: .infinity)
                .frame(height: 460)
                .overlay {
                    if let hero {
                        Image(uiImage: hero)
                            .resizable()
                            .scaledToFill()
                    }
                }
                .clipped()
                .overlay {
                    LinearGradient(colors: [.clear, .clear, Color(.systemBackground)], startPoint: .top, endPoint: .bottom)
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 12) {
                Text(name)
                    .font(.largeTitle.bold())
                    .accessibilityIdentifier("met.name")
                if let cat = detail?.cat {
                    HStack(spacing: 10) {
                        pill(symbol: "heart.fill", color: .red, words: "\(cat.likes ?? 0)")
                        if let gpa = cat.gpa {
                            pill(symbol: "graduationcap.fill", color: .orange, words: String(format: "GPA %.1f", gpa))
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 4)
        }
    }

    private func pill(symbol: String, color: Color, words: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .foregroundStyle(color)
            Text(words)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
        .glassEffect(.regular, in: .capsule)
        .accessibilityElement(children: .combine)
    }

    private func about(_ detail: CatDetail) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if let bio = detail.bio {
                Text(bio)
                    .font(.body)
            }
            HStack {
                figure(value: "\(detail.cat.posts ?? 0)", label: "Posts")
                Divider().frame(height: 36)
                figure(value: "Just now", label: "Last seen")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 24))
        .padding(.horizontal, 16)
        .accessibilityIdentifier("met.about")
    }

    private func figure(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.title3.bold())
            Text(label)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// The member first among those who met the cat.
    private var metBy: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Met by")
                .font(.headline)
            HStack(spacing: 12) {
                Circle()
                    .fill(Color.orange.gradient)
                    .frame(width: 40, height: 40)
                    .overlay {
                        Image(systemName: "person.fill")
                            .foregroundStyle(.white)
                    }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("You")
                        .font(.subheadline.weight(.semibold))
                    Text("Just now")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let hero {
                    Image(uiImage: hero)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 52, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .accessibilityHidden(true)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("met.you")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 24))
        .padding(.horizontal, 16)
    }

    /// Where the photos are: one quiet line, and why one is waiting.
    @ViewBuilder private var status: some View {
        let total = outbox.batch.count
        if total > 0 {
            VStack(alignment: .leading, spacing: 6) {
                if outbox.busy {
                    Text("\(outbox.sentCount) of \(total) sent")
                        .accessibilityIdentifier("scan.progress")
                } else {
                    Text(sentLine(total))
                        .accessibilityIdentifier("scan.sent")
                }
                ForEach(reasons, id: \.self) { why in
                    Label(why, systemImage: "arrow.clockwise")
                        .foregroundStyle(.orange)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("scan.retrying")
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 20)
        }
    }

    /// Every photo of the encounter on its way no more: sent, or some
    /// refused for good.
    private func sentLine(_ total: Int) -> String {
        if outbox.sentCount == total {
            return total == 1 ? "Sent: 1 photo" : "Sent: \(total) photos"
        }
        return "Sent: \(outbox.sentCount) of \(total) photos"
    }

    private var reasons: [String] {
        var counts: [String: Int] = [:]
        var order: [String] = []
        for shown in outbox.batch {
            guard case .retrying(let why) = outbox.states[shown.id] else { continue }
            if counts[why] == nil {
                order.append(why)
            }
            counts[why, default: 0] += 1
        }
        return order.map { why in
            let count = counts[why] ?? 1
            return "\(count == 1 ? "One photo" : "\(count) photos") did not go. \(why) The others are not held up."
        }
    }

    private func circle(_ symbol: String, label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3)
                .frame(width: 44, height: 44)
        }
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}

/// The post (§16): the encounter's photos (one can be left out), a few
/// words, the cat, "Location", and "Post".
struct NewPostScreen: View {
    let world: World
    @ObservedObject var outbox: Outbox
    @Binding var text: String
    @Binding var shareRegion: Bool
    @Binding var excluded: Set<String>
    let posting: Bool
    let cancel: () -> Void
    let send: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                photos
                VStack(alignment: .trailing, spacing: 6) {
                    TextField("What was the cat up to?", text: $text, axis: .vertical)
                        .lineLimit(3...8)
                        .accessibilityIdentifier("post.text")
                        .onChange(of: text) { _, now in
                            if ScanFlow.length(now) > ScanFlow.textLimit {
                                text = ScanFlow.cut(now)
                            }
                        }
                    // Counted as the server counts (`ScanFlow.length`), and
                    // only near the limit: the design shows no counter.
                    if ScanFlow.length(text) > ScanFlow.textLimit - 40 {
                        Text("\(ScanFlow.length(text))/\(ScanFlow.textLimit)")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("post.count")
                    }
                }
                .padding(16)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 22))
                .padding(.horizontal, 16)
                VStack(spacing: 0) {
                    HStack {
                        Text("Cat")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(catLine)
                            .font(.body.weight(.semibold))
                            .accessibilityIdentifier("post.cat")
                    }
                    .padding(16)
                    Divider().padding(.leading, 16)
                    Toggle(isOn: $shareRegion) {
                        Label("Location", systemImage: "mappin.and.ellipse")
                    }
                    .tint(.green)
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                    .accessibilityIdentifier("post.region")
                    // Never the exact spot: a campus place, rounded.
                    Text(shareRegion ? "Only you see roughly where, never the exact spot" : "Off: the spot stays with you")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                        .padding(.bottom, 14)
                        .accessibilityIdentifier("post.region-hint")
                }
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 22))
                .padding(.horizontal, 16)
            }
            .padding(.top, 8)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top) {
            ZStack {
                Text("New post")
                    .font(.headline)
                HStack {
                    Button(action: cancel) {
                        Image(systemName: "xmark")
                            .frame(width: 44, height: 44)
                    }
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel("Cancel")
                    .accessibilityIdentifier("newpost.cancel")
                    Spacer()
                    Button(action: send) {
                        if posting {
                            ProgressView()
                        } else {
                            Text("Post")
                                .font(.headline)
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .tint(.orange)
                    .disabled(posting || kept.isEmpty)
                    .accessibilityIdentifier("newpost.post")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    private var flowPhotos: [ScanFlow.Shot] {
        outbox.flow?.photos ?? []
    }

    private var kept: [ScanFlow.Shot] {
        flowPhotos.filter { !excluded.contains($0.id) }
    }

    private var catLine: String {
        guard let flow = outbox.flow else { return "" }
        if let proposal = flow.proposal {
            return proposal.name.map { "New cat: \($0)" } ?? "New cat"
        }
        if flow.unsure {
            return "Not sure"
        }
        return flow.catName ?? Cat.noName
    }

    private var photos: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(kept, id: \.id) { shot in
                    Group {
                        if let thumb = outbox.flowThumbs[shot.id] {
                            Image(uiImage: thumb)
                                .resizable()
                                .scaledToFill()
                        } else {
                            Color(.secondarySystemBackground)
                        }
                    }
                    .frame(width: 240, height: 300)
                    .clipShape(RoundedRectangle(cornerRadius: 28))
                    .overlay(alignment: .topTrailing) {
                        if kept.count > 1 {
                            Button {
                                excluded.insert(shot.id)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.footnote.weight(.bold))
                                    .frame(width: 30, height: 30)
                            }
                            .glassEffect(.regular.interactive(), in: .circle)
                            .padding(10)
                            .accessibilityLabel("Leave out")
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(kept.count == 1 ? "1 photo" : "\(kept.count) photos")
        .accessibilityIdentifier("post.photos")
    }
}

/// A new post from Feed's "+" (the owner, 2026-12-02): not the camera
/// first, but the post, its photos chosen from the phone first. More can
/// be added from the library or taken with the camera; then the words,
/// the cat ("Which cat is it?", the model's guess over these photos) and
/// "Location". Nothing is sent until "Post", which sends the photos as
/// one encounter with the cat said, and the post behind them.
struct ComposeScreen: View {
    let world: World
    @Binding var shots: [Chosen]
    @Binding var text: String
    @Binding var shareRegion: Bool
    let catLine: String
    let hasCat: Bool
    let working: Bool
    let cancel: () -> Void
    let library: () -> Void
    let camera: () -> Void
    let chooseCat: () -> Void
    let send: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if shots.isEmpty {
                    empty
                } else {
                    photos
                }
                VStack(alignment: .trailing, spacing: 6) {
                    TextField("What was the cat up to?", text: $text, axis: .vertical)
                        .lineLimit(3...8)
                        .accessibilityIdentifier("compose.text")
                        .onChange(of: text) { _, now in
                            if ScanFlow.length(now) > ScanFlow.textLimit {
                                text = ScanFlow.cut(now)
                            }
                        }
                    if ScanFlow.length(text) > ScanFlow.textLimit - 40 {
                        Text("\(ScanFlow.length(text))/\(ScanFlow.textLimit)")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(16)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 22))
                .padding(.horizontal, 16)
                VStack(spacing: 0) {
                    Button(action: chooseCat) {
                        HStack {
                            Text("Cat")
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(catLine)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(hasCat ? Color.primary : Color.orange)
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(16)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(shots.isEmpty)
                    .accessibilityIdentifier("compose.cat")
                    Divider().padding(.leading, 16)
                    Toggle(isOn: $shareRegion) {
                        Label("Location", systemImage: "mappin.and.ellipse")
                    }
                    .tint(.green)
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                    .accessibilityIdentifier("compose.region")
                    Text(shareRegion ? "Only you see roughly where, never the exact spot" : "Off: the spot stays with you")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                        .padding(.bottom, 14)
                }
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 22))
                .padding(.horizontal, 16)
            }
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top) {
            ZStack {
                Text("New post")
                    .font(.headline)
                HStack {
                    Button(action: cancel) {
                        Image(systemName: "xmark")
                            .frame(width: 44, height: 44)
                    }
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel("Cancel")
                    .accessibilityIdentifier("compose.cancel")
                    Spacer()
                    Button(action: send) {
                        if working {
                            ProgressView()
                        } else {
                            Text("Post")
                                .font(.headline)
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .tint(.orange)
                    .disabled(working || shots.isEmpty || !hasCat)
                    .accessibilityIdentifier("compose.post")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    /// No photo yet: the library first, the camera beside it.
    private var empty: some View {
        VStack(spacing: 14) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
                .padding(.top, 24)
            Text("Choose photos of the cat")
                .font(.headline)
            Button(action: library) {
                Label("Choose from library", systemImage: "photo.on.rectangle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .tint(.orange)
            .controlSize(.large)
            .accessibilityIdentifier("compose.library")
            Button(action: camera) {
                Label("Take a photo", systemImage: "camera.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            .accessibilityIdentifier("compose.camera")
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
    }

    /// The photos at 4:5, each with a way out, then two tiles to add more.
    private var photos: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(shots) { shot in
                    Image(uiImage: shot.thumb)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 240, height: 300)
                        .clipShape(RoundedRectangle(cornerRadius: 28))
                        .overlay(alignment: .topTrailing) {
                            Button {
                                shots.removeAll { $0.id == shot.id }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.footnote.weight(.bold))
                                    .frame(width: 30, height: 30)
                            }
                            .glassEffect(.regular.interactive(), in: .circle)
                            .padding(10)
                            .accessibilityLabel("Leave out")
                        }
                }
                VStack(spacing: 10) {
                    addTile("photo.on.rectangle", "Library", id: "compose.library", action: library)
                    addTile("camera.fill", "Camera", id: "compose.camera", action: camera)
                }
            }
            .padding(.horizontal, 16)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(shots.count == 1 ? "1 photo" : "\(shots.count) photos")
        .accessibilityIdentifier("compose.photos")
    }

    private func addTile(_ symbol: String, _ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.title2)
                Text(title)
                    .font(.footnote.weight(.semibold))
            }
            .frame(width: 110, height: 145)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 22))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}
