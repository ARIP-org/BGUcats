import SwiftUI

/// Cases, the reporter's side (docs/app-plan/09-cases.md, H2): a case for a
/// cat that is hurt or sick, opened from an encounter at the end of Scan a
/// cat, or on its own ("A cat needs help" on Scan a cat's first page,
/// #221); and the list of the member's cases in Profile, open and closed.
/// A case's page is CaseView.swift, Help needed HelpNeeded.swift (H7). All
/// of it only while `GET /me` says `cases.open`, for every member. The web
/// app has no such screens: the words are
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
struct CallButton: View {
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
/// My cases (and pinned on the reporter's case page), once a case has
/// waited two hours with nobody else reading it (`waiting.overdue`, CA4): with the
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
    static let pageTitle = "Emergency case"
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
    static let caseFailed = "This case could not be loaded."

    // Where the cat is (#221, CA3): the form says it is sent before
    // "Send"; the case's page shows it when the server sends it.
    static let placeLooking = "Finding where you are…"
    static let placeSent = "Your exact location is sent with this case, for the people who come to help. It is rounded when the case is closed."
    static let noPlace = "No location: describe where the cat is in the note."
    static let placeTitle = "Where the cat is"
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

    // Help needed and the Emergency case page (H7): the planner's draft
    // (#245) where the design has none.
    static let casesFailed = "The cases could not be loaded."
    static let someoneWhoLeft = "Someone who left"
    static let open = "Open"
    static let updates = "Updates"
    static let seen = "Seen"
    static let imGoing = "I'm going"
    static let catIsOK = "The cat is OK"
    static let youSaidOK = "You said the cat is OK"
    static let theReporter = "The reporter"
    static let share = "Share"
    static let more = "More"
    static let reportProblem = "Report a problem"
    static let deleteMine = "Delete my case"
    static let deleteAsk = "Delete this case? It leaves everyone's list."
    static let deleteYes = "Delete"
    static let isClosed = "This case is closed."
    static let isDeleted = "This case was deleted."
    static let ok = "OK"
    static let notChanged = "That did not work"
    // The volunteers' switch in Profile (CA13). The second sentence
    // until push on the phone (N2) is built.
    static let alertsTitle = "Tell me about cats that need help"
    static let alertsNote = "One notification for each new case. Notifications on this phone are not set up yet."
    static let alertsFailed = "The switch could not be changed. Try again."
    static let closeAsk = "Close…"
    static let howDidItEnd = "How did it end?"
    static let closeNote = "The person who reported it sees how it ended."
    static let falseAsk = "Close as a false report?"
    static let falseNote = "It counts against the person who reported it. Two false reports stop them opening cases."
    static let falseYes = "Close as false"
    static let messagePrompt = "Write a message"
    static let messagesClosed = "This case is closed. No more messages."
    static let messagesLimit = "That is enough messages on this case for today."
    static let you = "You"

    static func call(_ number: String) -> String {
        "Call \(number)"
    }

    /// "Open · 12 min".
    static func openFor(_ age: String) -> String {
        "\(open) · \(age)"
    }

    /// "Second Tester is on the way".
    static func onTheWay(_ name: String) -> String {
        "\(name) is on the way"
    }

    /// "Second Tester says the cat is OK".
    static func saysOK(_ name: String) -> String {
        "\(name) says the cat is OK"
    }

    /// "Closed: Taken to a vet".
    static func closedWith(_ ended: String) -> String {
        "Closed: \(ended)"
    }

    /// "1 of 2 people say the cat is OK": two close it.
    static func okCount(_ count: Int) -> String {
        "\(count) of \(CatCase.oksToClose) people say the cat is OK"
    }

    static func notDeleted(_ message: String) -> String {
        "It was not deleted: \(message)"
    }

    static func photo(_ number: Int) -> String {
        "Photo \(number)"
    }

    static func photoCount(_ count: Int) -> String {
        count == 1 ? "1 photo" : "\(count) photos"
    }

    /// "Opened 2 days ago", "Opened just now".
    static func opened(_ age: String) -> String {
        age == "Just now" ? "Opened just now" : "Opened \(age)"
    }

    /// How "Close…" offers an outcome: as the page says it once closed,
    /// but for a false report, which is asked about plainly.
    static func closeAs(_ outcome: String) -> String {
        outcome == "false_report" ? "A false report" : (self.outcome(outcome) ?? outcome)
    }

    /// An action on a case refused, in words, never the code.
    static func notMoved(code: String?, message: String) -> String {
        switch code {
        case "terms_required": "The terms changed. Tap again to read and accept them."
        case "own_case": "Not on your own case."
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
        case "ok": "The cat is OK"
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
