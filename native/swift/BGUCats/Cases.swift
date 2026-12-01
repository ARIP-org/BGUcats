import SwiftUI

/// Cases, the reporter's side (docs/app-plan/09-cases.md, H2): a case for a
/// cat that is hurt or sick, opened from an encounter at the end of Scan a
/// cat, or on its own ("A cat needs help" on Scan a cat's first page,
/// #221); the list of the member's cases in Profile; and a case's page. All of it only while `GET
/// /me` says `cases.member`. The web app has no such screens: the words are
/// the planner's draft (#201), all in `CasesWords`, so the owner changes
/// them in one edit and the coming design restyles the screens without
/// hunting for words. A case is a promise: the app says where it is and
/// never that help is coming.

/// What the form opens with: the encounter, its photos in order, the cat
/// its pick named, and the case's id, made once when the form opens, so a
/// retry is the same case.
struct CaseDraft: Identifiable {
    let caseId: String
    let encounterId: String
    let photoIds: [String]
    let catId: String?
    let catName: String?

    var id: String { caseId }

    /// From Scan a cat's flow. The cat only when the member said which:
    /// the cat met (docs/ui-v4-spec.md, §14), never a new one or none.
    init(flow: ScanFlow) {
        caseId = Ulid.make()
        encounterId = flow.encounterId
        photoIds = flow.photos.map(\.id)
        let picked = flow.catId != nil && !flow.unsure && flow.proposal == nil
        catId = picked ? flow.catId : nil
        catName = picked ? flow.catName : nil
    }
}

/// The sheet the line opens: the form, then, once the case is on the
/// server, its page. A swipe does not close it: a form half answered is not
/// lost by a slip of the thumb, and "Cancel" (or "Done") is the way out.
struct CaseSheet: View {
    let world: World
    let session: Session
    let draft: CaseDraft
    @ObservedObject var outbox: Outbox
    @Environment(\.dismiss) private var dismiss
    @State private var sent = false

    var body: some View {
        NavigationStack {
            Group {
                if sent {
                    CaseView(world: world, session: session, caseId: draft.caseId, justSent: true)
                } else {
                    CaseForm(world: world, session: session, draft: draft, outbox: outbox) {
                        sent = true
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(sent ? CasesWords.done : CasesWords.cancel) { dismiss() }
                        .accessibilityIdentifier("case.close")
                }
            }
        }
        .interactiveDismissDisabled()
        // The root's terms' dialog cannot come up over a sheet: this one
        // does, and the root's stays down while the sheet is up.
        .onAppear { session.termsSheet(true) }
        .onDisappear { session.termsSheet(false) }
        .termsDialog(session, inSheet: true)
    }
}

/// The form: first `GET /cases/info`. Not ready: it says cases cannot be
/// opened right now, and offers nothing to send. Ready: that this is not
/// an emergency service, the number to call and who answers it; the
/// photos (up to six, the first six to begin with, at least one); what is
/// wrong; a note; how urgent; whether the member can stay; the cat. "Send"
/// asks for the terms, then queues the case behind the encounter's photos.
struct CaseForm: View {
    let world: World
    let session: Session
    let draft: CaseDraft
    @ObservedObject var outbox: Outbox
    /// The case reached the server: the sheet shows its page.
    let sent: () -> Void
    @Environment(\.openURL) private var openURL

    enum Phase: Equatable {
        case loading
        case ready(CaseInfo)
        case notReady
        case failed
    }

    @State private var phase: Phase = .loading
    @State private var photos: [String]
    @State private var kinds: Set<String> = []
    @State private var text = ""
    @State private var urgency: String?
    @State private var stay: String?
    /// Queued, and waiting for the server's answer.
    @State private var sending = false
    /// A refusal, in words: the form stays, answers and all.
    @State private var said: String?
    /// The server asked for the terms although the account said they were
    /// accepted: the next "Send" reads the account again and asks.
    @State private var termsChanged = false
    /// Whether the phone knows where it is, as the form says before
    /// "Send". Never shown: the place itself is read again at "Send".
    @State private var located: Located = .looking

    enum Located: Equatable {
        case looking
        case found
        case missing
    }

    init(world: World, session: Session, draft: CaseDraft, outbox: Outbox, sent: @escaping () -> Void) {
        self.world = world
        self.session = session
        self.draft = draft
        _outbox = ObservedObject(wrappedValue: outbox)
        self.sent = sent
        _photos = State(initialValue: Array(draft.photoIds.prefix(CatCase.photoLimit)))
    }

    var body: some View {
        Form {
            switch phase {
            case .loading:
                Section {
                    ProgressView(CasesWords.loading)
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("case.loading")
                }
            case .notReady:
                Section {
                    Text(CasesWords.notReady)
                        .accessibilityIdentifier("case.not-ready")
                }
            case .failed:
                Section {
                    Text(CasesWords.formFailed)
                        .accessibilityIdentifier("case.form-failed")
                    Button(CasesWords.tryAgain) {
                        Task { await load() }
                    }
                    .accessibilityIdentifier("case.retry")
                }
            case .ready(let info):
                questions(info)
            }
        }
        .disabled(sending)
        .navigationTitle(CasesWords.formTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if sending {
                    ProgressView()
                } else if ready {
                    Button(CasesWords.send) {
                        Task { await send() }
                    }
                    .disabled(!complete)
                    .accessibilityIdentifier("case.send")
                }
            }
        }
        .task {
            guard phase == .loading else { return }
            world.trail.mark("case: form opened")
            await load()
        }
        .task {
            await locate()
        }
        .onChange(of: outbox.cases[draft.caseId]) { _, now in
            heard(now)
        }
        .onChange(of: text) { _, now in
            if ScanFlow.length(now) > CatCase.textLimit {
                text = ScanFlow.cut(now, to: CatCase.textLimit)
            }
        }
    }

    @ViewBuilder private func questions(_ info: CaseInfo) -> some View {
        Section {
            Text(CasesWords.notEmergency)
                .accessibilityIdentifier("case.not-emergency")
            if let number = info.number {
                CallButton(number: number, label: info.label, openURL: openURL)
            }
        }
        // Whether the phone's exact place goes with the case, before "Send".
        Section {
            switch located {
            case .looking:
                Label(CasesWords.placeLooking, systemImage: "location")
                    .foregroundStyle(.secondary)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(CasesWords.placeLooking)
                    .accessibilityIdentifier("case.place-line")
            case .found:
                Label(CasesWords.placeSent, systemImage: "location.fill")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(CasesWords.placeSent)
                    .accessibilityIdentifier("case.place-line")
            case .missing:
                Label(CasesWords.noPlace, systemImage: "location.slash")
                    .foregroundStyle(.orange)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(CasesWords.noPlace)
                    .accessibilityIdentifier("case.place-line")
            }
        }
        Section {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(Array(draft.photoIds.enumerated()), id: \.element) { number, photoId in
                    let chosen = photos.contains(photoId)
                    Button {
                        toggle(photoId)
                    } label: {
                        Tile(image: outbox.flowThumbs[photoId], gallery: false)
                            .opacity(chosen ? 1 : 0.4)
                            .overlay(alignment: .topTrailing) {
                                if chosen {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.white, Color.accentColor)
                                        .padding(4)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(CasesWords.photo(number + 1))
                    .accessibilityValue(chosen ? "chosen" : "not chosen")
                    .accessibilityIdentifier("case.photo.\(number + 1)")
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text(CasesWords.photos)
        } footer: {
            Text(CasesWords.photosNote)
        }
        Section(CasesWords.whatIsWrong) {
            ForEach(CatCase.kinds, id: \.self) { kind in
                let chosen = kinds.contains(kind)
                Button {
                    if chosen {
                        kinds.remove(kind)
                    } else {
                        kinds.insert(kind)
                    }
                } label: {
                    HStack {
                        Text(CasesWords.kind(kind) ?? kind)
                            .foregroundStyle(Color.primary)
                        Spacer()
                        if chosen {
                            Image(systemName: "checkmark")
                                .foregroundStyle(Color.accentColor)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .accessibilityValue(chosen ? "chosen" : "not chosen")
                .accessibilityIdentifier("case.kind.\(kind)")
            }
        }
        Section {
            TextField(CasesWords.notePrompt, text: $text, axis: .vertical)
                .lineLimit(2...5)
                .accessibilityIdentifier("case.note")
        } header: {
            Text(CasesWords.note)
        } footer: {
            Text("\(ScanFlow.length(text))/\(CatCase.textLimit)")
        }
        Section(CasesWords.howUrgent) {
            choices(CatCase.urgencies, chosen: $urgency, words: CasesWords.urgency, id: "case.urgency")
        }
        Section(CasesWords.canStay) {
            choices(CatCase.stays, chosen: $stay, words: CasesWords.stay, id: "case.stay")
        }
        if draft.catId != nil {
            Section(CasesWords.theCat) {
                Label(draft.catName ?? Cat.noName, systemImage: "cat")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(draft.catName ?? Cat.noName)
                    .accessibilityIdentifier("case.cat")
            }
        }
        if let waiting = waitingWords {
            Section {
                Label(waiting, systemImage: "arrow.clockwise")
                    .foregroundStyle(.orange)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(waiting)
                    .accessibilityIdentifier("case.waiting")
            }
        }
        if let said {
            Section {
                Label(said, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(said)
                    .accessibilityIdentifier("case.said")
            }
        }
    }

    /// One of a fixed list, as rows with a check: one at a time.
    private func choices(_ ids: [String], chosen: Binding<String?>, words: @escaping (String) -> String?, id: String) -> some View {
        ForEach(ids, id: \.self) { one in
            Button {
                chosen.wrappedValue = one
            } label: {
                HStack {
                    Text(words(one) ?? one)
                        .foregroundStyle(Color.primary)
                    Spacer()
                    if chosen.wrappedValue == one {
                        Image(systemName: "checkmark")
                            .foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)
                    }
                }
            }
            .accessibilityValue(chosen.wrappedValue == one ? "chosen" : "not chosen")
            .accessibilityAddTraits(chosen.wrappedValue == one ? .isSelected : [])
            .accessibilityIdentifier("\(id).\(one)")
        }
    }

    /// The number is set: the questions are up, and "Send" with them.
    private var ready: Bool {
        if case .ready = phase { return true }
        return false
    }

    /// Every answer the server needs is given.
    private var complete: Bool {
        !photos.isEmpty && !kinds.isEmpty && urgency != nil && stay != nil
    }

    /// Queued and not gone yet: why, if it was tried.
    private var waitingWords: String? {
        guard sending, case .some(.waiting(let why)) = outbox.cases[draft.caseId] else { return nil }
        return why.map { "\($0) \(CasesWords.kept)" }
    }

    /// Six at most, one at least, in the encounter's order.
    private func toggle(_ photoId: String) {
        if photos.contains(photoId) {
            guard photos.count > 1 else { return }
            photos.removeAll { $0 == photoId }
        } else {
            guard photos.count < CatCase.photoLimit else { return }
            let now = Set(photos + [photoId])
            photos = draft.photoIds.filter { now.contains($0) }
        }
    }

    /// Listens for the phone's place while the form is open: found, or
    /// none after ten seconds of looking (refused, or no fix in time). A
    /// fix that comes later still says so. Asking again is harmless: Scan
    /// a cat, under the form, asks too, and stops when it is left.
    private func locate() async {
        world.places.start()
        var waited = 0.0
        while !Task.isCancelled {
            if world.places.exact != nil {
                located = .found
            } else if located == .found || waited >= 10 {
                located = .missing
            }
            try? await Task.sleep(for: .seconds(1))
            waited += 1
        }
    }

    private func load() async {
        phase = .loading
        do {
            let info = try await world.backend.caseInfo()
            phase = info.ready ? .ready(info) : .notReady
            world.trail.mark(info.ready ? "case: form ready" : "case: form not ready")
        } catch {
            world.trail.mark("case: form not loaded (\((error as? ApiError)?.status ?? 0))")
            if FeedModel.signInEnded(error) { return }
            phase = .failed
        }
    }

    /// The terms first; then the case, queued behind the photos. Its id was
    /// made when the form opened: sending again is the same case.
    private func send() async {
        guard !sending, complete, let urgency, let stay else { return }
        said = nil
        do {
            guard try await session.termsFirst(changed: termsChanged) else { return }
        } catch {
            if FeedModel.signInEnded(error) { return }
            said = (error as? ApiError)?.message ?? CasesWords.tryAgain
            return
        }
        termsChanged = false
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Where the phone is at this moment, exact; none, and the case
        // goes without one. The trail says which, never where.
        let place = world.places.exact
        sending = true
        outbox.openCase(CaseBody(
            caseId: draft.caseId,
            sessionId: draft.encounterId,
            photoIds: photos,
            kinds: CatCase.kinds.filter { kinds.contains($0) },
            text: words.isEmpty ? nil : words,
            urgency: urgency,
            canStay: stay,
            catId: draft.catId,
            place: place
        ))
        world.trail.mark(place == nil ? "case: no place" : "case: place sent")
        world.trail.mark("case: queued")
    }

    /// What the queue says of this case.
    private func heard(_ state: Outbox.CaseState?) {
        guard sending else { return }
        switch state {
        case .sent:
            world.trail.mark("case: sent")
            sending = false
            sent()
        case .refused(let code, let message):
            world.trail.mark("case: refused (\(code ?? "no code"))")
            sending = false
            if code == "terms_required" {
                termsChanged = true
            }
            said = CasesWords.refused(code: code, message: message)
        default:
            break
        }
    }
}

/// The number to call, which a tap dials through the system (`tel:`), and
/// who answers it under it. Nothing else is promised.
private struct CallButton: View {
    let number: String
    let label: String?
    let openURL: OpenURLAction

    var body: some View {
        Button {
            let digits = number.filter { $0.isNumber || $0 == "+" }
            if let address = URL(string: "tel:\(digits)") {
                openURL(address)
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Label(CasesWords.call(number), systemImage: "phone")
                if let label, !label.isEmpty {
                    Text(label)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([CasesWords.call(number), label ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("case.call")
    }
}

/// "No one has looked at this case yet.", in plain sight at the top of
/// the reporter's case page and of My cases, once a case has waited two
/// hours with no responder moving it (`waiting.overdue`, CA4): with the
/// number to call and who answers it. It never says help is coming.
struct OverdueSection: View {
    let call: CatCase.Call?
    let openURL: OpenURLAction

    var body: some View {
        Section {
            Label(CasesWords.overdue, systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
                .foregroundStyle(.orange)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(CasesWords.overdue)
                .accessibilityIdentifier("case.overdue")
            if let call {
                Text(CasesWords.overdueCall)
                    .accessibilityIdentifier("case.overdue-call")
                CallButton(number: call.number, label: call.label, openURL: openURL)
            }
        }
    }
}

/// A case's page (`GET /cases/{caseId}`), read each time it opens and on a
/// pull: where it is, as four steps with the time each was reached; while
/// it is `sent`, that a person has not looked yet and the number to call;
/// when closed, how it ended; what was reported, the photos and the cat;
/// and the messages, with a field to write one while the case is open.
///
/// For a responder (`asResponder`, opened from "Cases to look at", H3)
/// also who reported it, their earlier false reports, who made each step,
/// and the moves the server allows from where the case is. Opening it
/// marks nothing: a case is seen when a responder says so.
struct CaseView: View {
    let world: World
    let session: Session
    let caseId: String
    /// Opened by "Send": the page says it was sent.
    var justSent = false
    /// Opened from the responders' list: the responder's page.
    var asResponder = false
    @Environment(\.openURL) private var openURL
    @State private var phase: Phase = .loading
    /// The move on its way to the server (`seen`, `going`, `closed`).
    @State private var moving: String?
    /// Someone else moved the case first: the page shows it as it is.
    @State private var notice: String?
    /// A move or a message refused, in words; nothing else changes.
    @State private var said: String?
    @State private var closeAsked = false
    /// The server asked for the terms although the account said they were
    /// accepted: the next write reads the account again and asks.
    @State private var termsChanged = false
    @State private var draft = ""
    /// Made once for each message, so a retry is the same message; a new
    /// one only once the server has it.
    @State private var messageId = Ulid.make()
    @State private var sendingMessage = false
    @State private var messageSaid: String?
    /// The server said the case is closed: the field goes.
    @State private var messagesClosed = false
    @FocusState private var writing: Bool

    enum Phase: Equatable {
        case loading
        case loaded(CatCase)
        case failed
    }

    var body: some View {
        List {
            switch phase {
            case .loading:
                Section {
                    ProgressView(CasesWords.loading)
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("case.loading")
                }
            case .failed:
                Section {
                    Text(CasesWords.caseFailed)
                        .accessibilityIdentifier("case.failed")
                    Button(CasesWords.tryAgain) {
                        Task { await load() }
                    }
                    .accessibilityIdentifier("case.retry")
                }
            case .loaded(let shown):
                page(shown)
            }
        }
        .navigationTitle(asResponder ? CasesWords.responderTitle : CasesWords.caseTitle)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await load()
        }
        .task {
            world.trail.mark(asResponder ? "case: opened by a responder" : "case: opened")
            await load()
        }
        .sheet(isPresented: $closeAsked) {
            CloseCaseSheet { outcome in
                Task { await move("closed", outcome: outcome) }
            }
        }
    }

    @ViewBuilder private func page(_ shown: CatCase) -> some View {
        // Nobody has looked for two hours: above everything else, plainly,
        // with the number to call (CA4). Never that help is coming.
        if !asResponder && shown.overdue {
            OverdueSection(call: shown.call, openURL: openURL)
        }
        if let notice {
            Section {
                Label(notice, systemImage: "arrow.triangle.2.circlepath")
                    .foregroundStyle(.orange)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(notice)
                    .accessibilityIdentifier("case.notice")
            }
        }
        if shown.status == "sent" && !asResponder && !shown.overdue {
            Section {
                Text(justSent ? CasesWords.sentNow : CasesWords.notLooked)
                    .font(.headline)
                    .accessibilityIdentifier("case.not-looked")
                if let call = shown.call {
                    CallButton(number: call.number, label: call.label, openURL: openURL)
                }
            }
        }
        if asResponder {
            reporter(shown)
            // Where the cat is: the responder's page alone (CA3).
            CasePlaceSection(world: world, place: shown.place, closed: shown.status == "closed")
        }
        Section(CasesWords.whereItIs) {
            ForEach(CatCase.steps, id: \.self) { step in
                stepRow(step, reached: shown.reached(step))
            }
        }
        if shown.status == "closed", let ended = CasesWords.outcome(shown.outcome) {
            Section(CasesWords.howItEnded) {
                Text(ended)
                    .accessibilityIdentifier("case.outcome")
            }
        }
        if asResponder && !shown.moves.isEmpty {
            moves(shown)
        }
        Section(asResponder ? CasesWords.whatWasReported : CasesWords.reported) {
            let wrong = shown.kinds.compactMap(CasesWords.kind)
            if !wrong.isEmpty {
                Text(wrong.joined(separator: ", "))
                    .accessibilityIdentifier("case.kinds")
            }
            if let urgency = shown.urgency.flatMap(CasesWords.urgency) {
                LabeledContent(CasesWords.howUrgent, value: urgency)
                    .accessibilityIdentifier("case.urgency")
            }
            if let stay = shown.canStay.flatMap(CasesWords.stay) {
                LabeledContent(asResponder ? CasesWords.reporterStays : CasesWords.canStay, value: stay)
                    .accessibilityIdentifier("case.stay")
            }
            if !shown.text.isEmpty {
                Text(shown.text)
                    .accessibilityIdentifier("case.note")
            }
            if let at = shown.createdAt {
                Text(CasesWords.opened(PostCard.age(of: at, now: world.now())))
                    .foregroundStyle(.secondary)
            }
        }
        if !shown.photos.isEmpty {
            Section(CasesWords.photos) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(shown.photos) { photo in
                        PhotoView(url: photo.thumb ?? photo.medium, photos: world.photos)
                            .aspectRatio(1, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .accessibilityHidden(true)
                    }
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(CasesWords.photoCount(shown.photos.count))
                .accessibilityIdentifier("case.photos")
            }
        }
        if let catId = shown.catId {
            Section(CasesWords.theCat) {
                NavigationLink {
                    CatView(world: world, session: session, catId: catId)
                        .onAppear {
                            world.trail.mark("case: opened its cat")
                        }
                } label: {
                    HStack(spacing: 12) {
                        PhotoView(url: shown.catCover, photos: world.photos)
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .accessibilityHidden(true)
                        Text(shown.catName ?? Cat.noName)
                    }
                }
                .accessibilityIdentifier("case.cat")
            }
        }
        messages(shown)
    }

    /// Who reported it (their name and photo; "Someone who left" once the
    /// account went) and how many of their other cases were closed as
    /// false reports, when any were. Never a phone number or an address.
    @ViewBuilder private func reporter(_ shown: CatCase) -> some View {
        Section(CasesWords.reportedBy) {
            HStack(spacing: 12) {
                if let person = shown.reporter {
                    AvatarView(person: person, photos: world.photos)
                    Text(person.shownName)
                } else {
                    Image(systemName: "person.crop.circle.badge.questionmark")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(CasesWords.someoneWhoLeft)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("case.reporter")
            if shown.falseReports > 0 {
                Label(CasesWords.falseReports(shown.falseReports), systemImage: "exclamationmark.bubble")
                    .foregroundStyle(.orange)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(CasesWords.falseReports(shown.falseReports))
                    .accessibilityIdentifier("case.false-reports")
            }
        }
    }

    /// The moves the server allows from where the case is: "I've seen it"
    /// from `sent`, "I'm going" before `going`, and "Close…" from any open
    /// status, which asks how it ended.
    @ViewBuilder private func moves(_ shown: CatCase) -> some View {
        Section {
            ForEach(shown.moves.filter { $0 != "closed" }, id: \.self) { step in
                Button {
                    Task { await move(step) }
                } label: {
                    HStack {
                        Label(CasesWords.move(step), systemImage: CasesWords.symbol(step))
                        Spacer()
                        if moving == step {
                            ProgressView()
                        }
                    }
                }
                .accessibilityIdentifier("case.move.\(step)")
            }
            if shown.moves.contains("closed") {
                Button {
                    said = nil
                    closeAsked = true
                } label: {
                    HStack {
                        Label(CasesWords.closeAsk, systemImage: "checkmark.circle")
                        Spacer()
                        if moving == "closed" {
                            ProgressView()
                        }
                    }
                }
                .accessibilityIdentifier("case.move.close")
            }
            if let said {
                Label(said, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(said)
                    .accessibilityIdentifier("case.said")
            }
        } header: {
            Text(CasesWords.moveOn)
        }
        .disabled(moving != nil)
    }

    /// The messages, oldest first, the reader's own set apart; while the
    /// case is open, a field and "Send"; once it is closed, that it is.
    @ViewBuilder private func messages(_ shown: CatCase) -> some View {
        Section {
            if shown.messages.isEmpty {
                Text(CasesWords.noMessages)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("case.messages.none")
            }
            ForEach(shown.messages) { message in
                messageRow(message)
                    .listRowBackground(message.mine ? Color.accentColor.opacity(0.14) : nil)
            }
            if shown.status == "closed" || messagesClosed {
                Label(CasesWords.messagesClosed, systemImage: "lock")
                    .foregroundStyle(.secondary)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(CasesWords.messagesClosed)
                    .accessibilityIdentifier("case.messages.closed")
            } else if shown.isOpen {
                HStack(alignment: .bottom, spacing: 8) {
                    TextField(CasesWords.messagePrompt, text: $draft, axis: .vertical)
                        .lineLimit(1...4)
                        .focused($writing)
                        .disabled(sendingMessage)
                        .accessibilityIdentifier("case.message.field")
                    if sendingMessage {
                        ProgressView()
                    } else {
                        Button(CasesWords.send) {
                            Task { await sendMessage() }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("case.message.send")
                    }
                }
                .onChange(of: draft) { _, now in
                    if ScanFlow.length(now) > CatCase.messageLimit {
                        draft = ScanFlow.cut(now, to: CatCase.messageLimit)
                    }
                }
                if let messageSaid {
                    Label(messageSaid, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(messageSaid)
                        .accessibilityIdentifier("case.message.said")
                }
            }
        } header: {
            Text(CasesWords.messages)
        } footer: {
            if shown.isOpen && !messagesClosed {
                Text("\(ScanFlow.length(draft))/\(CatCase.messageLimit)")
            }
        }
    }

    /// One message: who wrote it as the server names them (the reader's
    /// own "You"), which side, when, and the words.
    private func messageRow(_ message: CatCase.Message) -> some View {
        let who = message.mine ? CasesWords.you : (message.name ?? CasesWords.someoneWhoLeft)
        let when = message.at.map { PostCard.age(of: $0, now: world.now()) }
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(who)
                    .font(.subheadline.weight(.semibold))
                if let side = CasesWords.side(message.from) {
                    Text(side)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let when {
                    Text(when)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Text(message.text)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityValue(message.mine ? "mine" : "")
        .accessibilityIdentifier("case.message.\(message.id)")
    }

    /// One of the four steps: marked, with the time, when the server sent
    /// it; unmarked otherwise. A responder also reads who made it.
    private func stepRow(_ step: String, reached: CatCase.Step?) -> some View {
        let words = CasesWords.status(step) ?? step
        let when = reached?.at.map { PostCard.age(of: $0, now: world.now()) }
        let by: String? = asResponder && reached != nil ? (reached?.by ?? CasesWords.someoneWhoLeft) : nil
        return HStack(spacing: 12) {
            Image(systemName: reached != nil ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(reached != nil ? Color.accentColor : Color.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(words)
                    .foregroundStyle(reached != nil ? Color.primary : Color.secondary)
                if let by {
                    Text(by)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let when {
                Text(when)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([words, by ?? "", when ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityValue(reached != nil ? "reached" : "not reached")
        .accessibilityIdentifier("case.step.\(step)")
    }

    private func load() async {
        do {
            let read = try await world.backend.catCase(id: caseId)
            phase = .loaded(read)
            world.trail.mark("case: shown")
        } catch {
            world.trail.mark("case: not loaded (\((error as? ApiError)?.status ?? 0))")
            if FeedModel.signInEnded(error) { return }
            // A page on screen stays when a pull fails.
            if case .loaded = phase { return }
            phase = .failed
        }
    }

    /// The terms first, as before any write. False: not now (declined, or
    /// a failure said in `say`).
    private func termsFirst(say: (String) -> Void) async -> Bool {
        do {
            guard try await session.termsFirst(changed: termsChanged) else { return false }
        } catch {
            if FeedModel.signInEnded(error) { return false }
            say((error as? ApiError)?.message ?? CasesWords.tryAgain)
            return false
        }
        termsChanged = false
        return true
    }

    /// A responder's move (`PUT /cases/{caseId}/status`). Someone else's
    /// move first (`changed`), or a case closed meanwhile (`closed`): the
    /// page shows the case as the answer carries it, and says so. Any
    /// other refusal is said in words and changes nothing on screen.
    private func move(_ status: String, outcome: String? = nil) async {
        guard moving == nil else { return }
        notice = nil
        said = nil
        guard await termsFirst(say: { said = $0 }) else { return }
        moving = status
        defer { moving = nil }
        do {
            let now = try await world.backend.moveCase(id: caseId, status: status, outcome: outcome)
            phase = .loaded(now)
            world.trail.mark("case: moved")
        } catch let refusal as ApiError where (refusal.code == "changed" || refusal.code == "closed") && refusal.current != nil {
            if let current = refusal.current {
                phase = .loaded(current)
            }
            notice = CasesWords.someoneElse
            world.trail.mark("case: moved first by someone else")
        } catch {
            if FeedModel.signInEnded(error) { return }
            let refusal = error as? ApiError
            world.trail.mark("case: not moved (\(refusal?.code ?? "\(refusal?.status ?? 0)"))")
            if refusal?.code == "terms_required" {
                termsChanged = true
            }
            said = CasesWords.notMoved(code: refusal?.code, message: refusal?.message ?? CasesWords.tryAgain)
        }
    }

    /// A message (`POST /cases/{caseId}/messages`), its id made once: a
    /// retry is the same message. One that fails stays in the field.
    private func sendMessage() async {
        let words = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sendingMessage, !words.isEmpty else { return }
        messageSaid = nil
        guard await termsFirst(say: { messageSaid = $0 }) else { return }
        sendingMessage = true
        defer { sendingMessage = false }
        do {
            let sent = try await world.backend.sendCaseMessage(caseId: caseId, messageId: messageId, text: words)
            draft = ""
            writing = false
            messageId = Ulid.make()
            if case .loaded(var shown) = phase, !shown.messages.contains(where: { $0.id == sent.id }) {
                shown.messages.append(sent)
                phase = .loaded(shown)
            }
            world.trail.mark("case: message sent")
        } catch {
            if FeedModel.signInEnded(error) { return }
            let refusal = error as? ApiError
            world.trail.mark("case: message not sent (\(refusal?.code ?? "\(refusal?.status ?? 0)"))")
            switch refusal?.code {
            case "closed":
                messagesClosed = true
                writing = false
                await load()
            case "terms_required":
                termsChanged = true
                messageSaid = CasesWords.messageRefused(code: refusal?.code, message: refusal?.message ?? "")
            default:
                messageSaid = CasesWords.messageRefused(code: refusal?.code, message: refusal?.message ?? CasesWords.tryAgain)
            }
        }
    }
}

/// "Close…": how the case ended, one of the server's outcomes. "A false
/// report" asks once more before it is sent: it counts against the person
/// who reported it.
private struct CloseCaseSheet: View {
    let close: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var falseAsked = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(CatCase.outcomes, id: \.self) { outcome in
                        Button {
                            if outcome == "false_report" {
                                falseAsked = true
                            } else {
                                dismiss()
                                close(outcome)
                            }
                        } label: {
                            Text(CasesWords.closeAs(outcome))
                                .foregroundStyle(outcome == "false_report" ? Color.red : Color.primary)
                        }
                        .accessibilityIdentifier("case.outcome.\(outcome)")
                    }
                } footer: {
                    Text(CasesWords.closeNote)
                }
            }
            .navigationTitle(CasesWords.howDidItEnd)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(CasesWords.cancel) { dismiss() }
                        .accessibilityIdentifier("case.close-cancel")
                }
            }
            .alert(CasesWords.falseAsk, isPresented: $falseAsked) {
                Button(CasesWords.falseYes, role: .destructive) {
                    dismiss()
                    close("false_report")
                }
                Button(CasesWords.cancel, role: .cancel) {}
            } message: {
                Text(CasesWords.falseNote)
            }
        }
    }
}

/// My cases (`GET /cases/mine`), opened from Profile: newest first, what
/// is wrong, when, and the status in words. Read each time it shows, so a
/// case's page gone back from leaves the list as the server now has it.
struct MyCasesView: View {
    let world: World
    let session: Session
    @Environment(\.openURL) private var openURL
    @State private var cases: [CatCase] = []
    @State private var phase: Phase = .loading

    enum Phase {
        case loading
        case loaded
        case failed
    }

    var body: some View {
        List {
            switch phase {
            case .loading:
                Section {
                    ProgressView(CasesWords.loading)
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("my-cases.loading")
                }
            case .failed:
                Section {
                    Text(CasesWords.listFailed)
                        .accessibilityIdentifier("my-cases.failed")
                    Button(CasesWords.tryAgain) {
                        Task { await load() }
                    }
                    .accessibilityIdentifier("my-cases.retry")
                }
            case .loaded:
                if cases.isEmpty {
                    Section {
                        Text(CasesWords.none)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("my-cases.none")
                    }
                } else {
                    if let late = cases.first(where: \.overdue) {
                        OverdueSection(call: late.call, openURL: openURL)
                    }
                    Section {
                        ForEach(cases) { shown in
                            NavigationLink {
                                CaseView(world: world, session: session, caseId: shown.id)
                            } label: {
                                row(shown)
                            }
                            .accessibilityIdentifier("case.\(shown.id)")
                        }
                    }
                }
            }
        }
        .navigationTitle(CasesWords.myCases)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await load()
        }
        .task {
            world.trail.mark("my cases: opened")
            await load()
        }
    }

    /// What is wrong; when it was opened; where it is. Read as one.
    private func row(_ shown: CatCase) -> some View {
        let wrong = shown.kinds.compactMap(CasesWords.kind)
        return VStack(alignment: .leading, spacing: 3) {
            Text(wrong.isEmpty ? CasesWords.aCase : wrong.joined(separator: ", "))
                .font(.body.weight(.semibold))
            if let at = shown.createdAt {
                Text(CasesWords.opened(PostCard.age(of: at, now: world.now())))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if let status = CasesWords.status(shown.status) {
                Label(status, systemImage: CasesWords.symbol(shown.status))
                    .font(.subheadline)
                    .foregroundStyle(shown.status == "closed" ? Color.secondary : Color.primary)
            }
            if shown.overdue {
                Label(CasesWords.overdue, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private func load() async {
        do {
            let answer = try await world.backend.myCases()
            cases = answer
            phase = .loaded
            world.trail.mark("my cases: \(answer.count) listed")
        } catch {
            world.trail.mark("my cases: not loaded (\((error as? ApiError)?.status ?? 0))")
            if FeedModel.signInEnded(error) { return }
            // A list on screen stays when a pull fails.
            if case .loaded = phase { return }
            phase = .failed
        }
    }
}

/// Every word of cases: the planner's draft (#201), since the web app has
/// no such screens. Here alone, so they change in one edit.
enum CasesWords {
    static let line = "Does this cat look hurt or sick?"
    static let formTitle = "A cat that needs help"
    static let caseTitle = "Your case"
    static let myCases = "My cases"
    static let loading = "Loading…"
    static let tryAgain = "Try again"
    static let cancel = "Cancel"
    static let done = "Done"
    static let send = "Send"

    static let notReady = "Cases cannot be opened right now."
    static let formFailed = "The form could not be loaded."
    static let notEmergency = "This is not an emergency service. If the cat needs help now, call:"
    static let photos = "Photos"
    static let photosNote = "Up to six. Tap one to leave it out."
    static let whatIsWrong = "What is wrong?"
    static let note = "A note · optional"
    static let notePrompt = "What did you see?"
    static let howUrgent = "How urgent?"
    static let canStay = "Can you stay with the cat?"
    static let theCat = "The cat"
    static let kept = "It is kept on this phone and goes by itself."
    static let rateLimited = "You have opened three cases today."

    static let sentNow = "Sent. A person has not looked yet."
    static let notLooked = "A person has not looked yet."
    static let whereItIs = "Where it is"
    static let howItEnded = "How it ended"
    static let reported = "What you reported"
    static let caseFailed = "This case could not be loaded."

    // Where the cat is (#221, CA3): the form says it is sent before
    // "Send"; the responder's page shows it.
    static let placeLooking = "Finding where you are…"
    static let placeSent = "Your exact location is sent with this case, for the people who come to help. It is rounded when the case is closed."
    static let noPlace = "No location: describe where the cat is in the note."
    static let placeTitle = "Where the cat is"
    static let noPlaceSent = "No location was sent."
    static let placeApproximate = "Approximate: rounded to about 100 m when the case was closed."
    static let openInMaps = "Open in Maps"
    static let mapsName = "The cat of this case"

    // Nobody has looked yet (#221, CA4).
    static let overdue = "No one has looked at this case yet."
    static let overdueCall = "If the cat needs help now, call:"
    static let waitingLong = "Waiting over two hours"

    // A case on its own (#221): "A cat needs help" beside "Scan a cat".
    static let start = "A cat needs help"
    static let startHint = "Photos of the cat that needs help. Then the case form."
    static let next = "Next"
    static let toForm = "The case form"

    static let none = "You have not opened a case."
    static let listFailed = "Your cases could not be loaded."
    static let aCase = "A case"

    // The responders' side (H3) and messages: the planner's draft (#209).
    static let toLookAt = "Cases to look at"
    static let responderTitle = "Case"
    static let closedTitle = "Closed"
    static let noneOpen = "No open cases."
    static let noneClosed = "No closed cases."
    static let casesFailed = "The cases could not be loaded."
    static let moreFailed = "More could not be loaded."
    static let reportedBy = "Who reported it"
    static let someoneWhoLeft = "Someone who left"
    static let whatWasReported = "What was reported"
    static let reporterStays = "Can they stay with the cat?"
    static let moveOn = "Move it on"
    static let closeAsk = "Close…"
    static let howDidItEnd = "How did it end?"
    static let closeNote = "The person who reported it sees how it ended."
    static let falseAsk = "Close as a false report?"
    static let falseNote = "It counts against the person who reported it. Two false reports stop them opening cases."
    static let falseYes = "Close as false"
    static let someoneElse = "Someone else updated this case."
    static let messages = "Messages"
    static let noMessages = "No messages yet."
    static let messagePrompt = "Write a message"
    static let messagesClosed = "This case is closed. No more messages."
    static let messagesLimit = "That is enough messages on this case for today."
    static let you = "You"

    static func call(_ number: String) -> String {
        "Call \(number)"
    }

    static func photo(_ number: Int) -> String {
        "Photo \(number)"
    }

    /// "Within about 9 m".
    static func accuracy(_ metres: Double) -> String {
        "Within about \(Int(metres.rounded())) m"
    }

    static func photoCount(_ count: Int) -> String {
        count == 1 ? "1 photo" : "\(count) photos"
    }

    /// "Opened 2 days ago", "Opened just now".
    static func opened(_ age: String) -> String {
        age == "Just now" ? "Opened just now" : "Opened \(age)"
    }

    /// "2 earlier false reports".
    static func falseReports(_ count: Int) -> String {
        count == 1 ? "1 earlier false report" : "\(count) earlier false reports"
    }

    /// A responder's move, by the status it moves to.
    static func move(_ status: String) -> String {
        switch status {
        case "seen": "I've seen it"
        case "going": "I'm going"
        default: closeAsk
        }
    }

    /// How "Close…" offers an outcome: as the page says it once closed,
    /// but for a false report, which is asked about plainly.
    static func closeAs(_ outcome: String) -> String {
        outcome == "false_report" ? "A false report" : (self.outcome(outcome) ?? outcome)
    }

    /// Which side wrote a message; nil for one this app does not know.
    static func side(_ from: String) -> String? {
        switch from {
        case "reporter": "Reported it"
        case "responder": "Responder"
        default: nil
        }
    }

    /// A move refused, in words, never the code.
    static func notMoved(code: String?, message: String) -> String {
        switch code {
        case "terms_required": "The terms changed. Tap again to read and accept them."
        default: "It was not changed: \(message)"
        }
    }

    /// A message refused, in words, never the code. It stays in the field.
    static func messageRefused(code: String?, message: String) -> String {
        switch code {
        case "rate_limited": messagesLimit
        case "terms_required": refused(code: code, message: message)
        default: "It was not sent: \(message)"
        }
    }

    /// A refusal, in words, never the code.
    static func refused(code: String?, message: String) -> String {
        switch code {
        case "not_ready": notReady
        case "rate_limited": rateLimited
        case "terms_required": "The terms changed. Tap Send to read and accept them."
        default: "It was not sent: \(message)"
        }
    }

    /// What is wrong (`kinds`); nil for one this app does not know.
    static func kind(_ kind: String) -> String? {
        switch kind {
        case "hurt": "Hurt or bleeding"
        case "limping": "Limping"
        case "eyes": "Eyes or nose"
        case "thin": "Very thin"
        case "still": "Not moving"
        case "kitten": "A kitten alone"
        case "other": "Something else"
        default: nil
        }
    }

    static func urgency(_ urgency: String) -> String? {
        switch urgency {
        case "now": "Now"
        case "today": "Today"
        case "wait": "It can wait"
        default: nil
        }
    }

    static func stay(_ stay: String) -> String? {
        switch stay {
        case "stay": "I can stay"
        case "back": "I can come back"
        case "no": "No"
        default: nil
        }
    }

    /// Where a case is, by `status`; nil for one this app does not know,
    /// and no step or line says it, never the raw word.
    static func status(_ status: String?) -> String? {
        switch status {
        case "sent": "Sent"
        case "seen": "Seen by a person"
        case "going": "Someone is going"
        case "closed": "Closed"
        default: nil
        }
    }

    static func symbol(_ status: String?) -> String {
        switch status {
        case "seen": "eye"
        case "going": "figure.walk"
        case "closed": "checkmark.circle"
        default: "paperplane"
        }
    }

    /// How a closed case ended, by `outcome`; nil for one this app does
    /// not know, and the page shows none.
    static func outcome(_ outcome: String?) -> String? {
        switch outcome {
        case "vet": "Taken to a vet"
        case "treated": "Treated on the spot"
        case "not_found": "The cat was not found"
        case "cared_for": "Already being cared for"
        case "not_needed": "No help was needed"
        case "false_report": "Closed as a false report"
        default: nil
        }
    }
}
