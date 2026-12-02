import SwiftUI

/// The Emergency case page (docs/ui-v4-spec.md, §9, Figma `50:440`; H7 of
/// docs/app-plan/09-cases.md): one page for every member, the reporter's
/// and everyone else's, pushed with the tab bar still there. Read each time
/// it opens and on a pull.
///
/// - Top: the title, and `ellipsis` with Share (a plain sentence, no place
///   and no name), Report a problem, and for the reporter alone Delete my
///   case, asked once more first.
/// - Content: the tag and "Open · 12 min" (or how it ended); the title; a
///   map with a red pin and "Open in Maps" when the case carries a place,
///   nothing when it does not; "Possibly {cat} ›"; the note; the photos the
///   reporter sent; the updates (who is on the way, who says the cat is OK,
///   seen, closed) and the messages, with a field while it is open.
/// - Bottom, pinned above the tab bar: "I can help" and "The cat is OK",
///   and how many say so. Neither on one's own case, where the page says
///   where the case stands instead, and plainly when nobody has looked for
///   two hours, with the number to call. An admin also has "Close…".
///
/// Opening it is a read: the server marks a `sent` case `seen` when a
/// member other than its reporter reads it. A 409 `closed` on any action
/// reads the case again and says it is closed; a case that is gone (404)
/// says it was deleted, and goes back.
struct CaseView: View {
    let world: World
    @ObservedObject var session: Session
    let caseId: String
    /// Opened by "Send": the page says it was sent.
    var justSent = false
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @State private var phase: Phase = .loading
    /// The action on its way to the server.
    @State private var acting: Action?
    /// The case closed meanwhile: the page shows it as it is, and says so.
    @State private var notice: String?
    /// An action refused, in words; nothing else changes.
    @State private var said: String?
    @State private var closeAsked = false
    @State private var deleteAsked = false
    @State private var reporting = false
    /// The case is gone: the page says so, and OK goes back.
    @State private var goneShown = false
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
        case gone
    }

    enum Action: Equatable {
        case going
        case ok
        case close
        case delete
    }

    /// Apple's Maps, by its own address (maps.apple.com), with a pin at the
    /// place: iOS hands it to the Maps app.
    static func maps(_ place: CatCase.Place) -> URL? {
        var parts = URLComponents(string: "https://maps.apple.com/")
        parts?.queryItems = [
            URLQueryItem(name: "ll", value: "\(place.lat),\(place.lon)"),
            URLQueryItem(name: "q", value: CasesWords.mapsName),
        ]
        return parts?.url
    }

    private var admin: Bool {
        session.me?.isAdmin == true
    }

    var body: some View {
        content
            .navigationTitle(CasesWords.pageTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if case .loaded(let shown) = phase {
                        menu(shown)
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if case .loaded(let shown) = phase {
                    bottom(shown)
                }
            }
            .task {
                world.trail.mark("case: opened")
                await load()
            }
            .sheet(isPresented: $closeAsked) {
                CloseCaseSheet { outcome in
                    Task { await close(outcome) }
                }
            }
            .sheet(isPresented: $reporting) {
                ReportView(caseId: caseId, world: world)
            }
            .alert(CasesWords.deleteAsk, isPresented: $deleteAsked) {
                Button(CasesWords.deleteYes, role: .destructive) {
                    Task { await delete() }
                }
                Button(CasesWords.cancel, role: .cancel) {}
            }
            .alert(CasesWords.isDeleted, isPresented: $goneShown) {
                Button(CasesWords.ok) {
                    dismiss()
                }
            }
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .loading:
            ProgressView(CasesWords.loading)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("case.loading")
        case .failed:
            ContentUnavailableView {
                Label(CasesWords.caseFailed, systemImage: "wifi.exclamationmark")
            } actions: {
                Button(CasesWords.tryAgain) {
                    Task { await load() }
                }
                .buttonStyle(.glassProminent)
                .accessibilityIdentifier("case.retry")
            }
            .accessibilityIdentifier("case.failed")
        case .gone:
            ContentUnavailableView {
                Label(CasesWords.isDeleted, systemImage: "trash")
            }
            .accessibilityIdentifier("case.gone")
        case .loaded(let shown):
            ScrollView {
                page(shown)
                    .padding()
            }
            .refreshable {
                await load()
            }
            .scrollEdgeEffectStyle(.soft, for: .bottom)
        }
    }

    // MARK: The top

    /// `ellipsis`: Share, Report a problem, and the reporter's Delete my
    /// case.
    private func menu(_ shown: CatCase) -> some View {
        Menu {
            ShareLink(item: HelpWords.share(shown)) {
                Label(CasesWords.share, systemImage: "square.and.arrow.up")
            }
            .accessibilityIdentifier("case.menu.share")
            if !shown.mine {
                Button(CasesWords.reportProblem, systemImage: "exclamationmark.bubble") {
                    reporting = true
                }
                .accessibilityIdentifier("case.menu.report")
            }
            if shown.mine {
                Button(CasesWords.deleteMine, systemImage: "trash", role: .destructive) {
                    said = nil
                    deleteAsked = true
                }
                .accessibilityIdentifier("case.menu.delete")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
        }
        .accessibilityLabel(CasesWords.more)
        .accessibilityIdentifier("case.menu")
    }

    // MARK: The content

    @ViewBuilder private func page(_ shown: CatCase) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if let notice {
                Label(notice, systemImage: "lock")
                    .font(.headline)
                    .foregroundStyle(.orange)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(notice)
                    .accessibilityIdentifier("case.notice")
            }
            HStack(spacing: 8) {
                Text(HelpWords.emergency)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.red)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.red.opacity(0.15), in: Capsule())
                if let opened = state(shown) {
                    Text(opened)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("case.state")
                }
                Spacer(minLength: 0)
            }
            Text(HelpWords.title(shown.kinds))
                .font(.title2.weight(.bold))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("case.title")
            if let place = shown.place {
                map(place)
            }
            if let catId = shown.catId {
                NavigationLink {
                    CatView(world: world, session: session, catId: catId)
                        .onAppear {
                            world.trail.mark("case: opened its cat")
                        }
                } label: {
                    HStack(spacing: 2) {
                        Text(HelpWords.possibly(shown.catName ?? Cat.noName))
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.orange)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(HelpWords.possibly(shown.catName ?? Cat.noName))
                .accessibilityIdentifier("case.cat")
            }
            if !shown.text.isEmpty {
                Text(shown.text)
                    .font(.body)
                    .accessibilityIdentifier("case.note")
            }
            if !shown.photos.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(shown.photos) { photo in
                        PhotoView(url: photo.thumb ?? photo.medium, photos: world.photos)
                            .aspectRatio(1, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(CasesWords.photoCount(shown.photos.count))
                .accessibilityIdentifier("case.photos")
            }
            updates(shown)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "Open · 12 min", or how it ended; nothing for a status this app does
    /// not know.
    private func state(_ shown: CatCase) -> String? {
        if shown.isOpen, let at = shown.createdAt {
            return CasesWords.openFor(HelpWords.age(of: at, now: world.now()))
        }
        if shown.isOpen {
            return CasesWords.open
        }
        if shown.status == "closed" {
            return CasesWords.outcome(shown.outcome) ?? CasesWords.status("closed")
        }
        return nil
    }

    /// A non-interactive map of the system's with a red pin, and a glass
    /// "Open in Maps" on it. The trail says Maps was opened, never where.
    private func map(_ place: CatCase.Place) -> some View {
        CaseMap(lat: place.lat, lon: place.lon, accuracyM: place.accuracyM, pin: CasesWords.placeTitle)
            .frame(height: 180)
            .clipShape(RoundedRectangle(cornerRadius: 20))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(CasesWords.placeTitle)
            .accessibilityIdentifier("case.place.map")
            .overlay(alignment: .bottomTrailing) {
                Button {
                    world.trail.mark("case: opened in Maps")
                    if let address = CaseView.maps(place) {
                        openURL(address)
                    }
                } label: {
                    Label(CasesWords.openInMaps, systemImage: "map")
                }
                .buttonStyle(.glass)
                .padding(10)
                .accessibilityIdentifier("case.place.open")
            }
    }

    /// The updates (a coloured dot, a sentence, the time when the server
    /// has one): seen, who is on the way, who says the cat is OK, closed;
    /// then the messages in order, and the field while the case is open.
    @ViewBuilder private func updates(_ shown: CatCase) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(CasesWords.updates)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if let seen = shown.history.last(where: { $0.status == "seen" }), shown.reached("seen") != nil {
                update(CasesWords.seen, at: seen.at, color: .blue, id: "case.update.seen")
            }
            ForEach(shown.going) { helper in
                update(CasesWords.onTheWay(helper.name), at: nil, color: .green, id: "case.update.going.\(helper.userId)")
            }
            ForEach(shown.ok) { helper in
                update(CasesWords.saysOK(helper.name), at: nil, color: .teal, id: "case.update.ok.\(helper.userId)")
            }
            if shown.status == "closed", let ended = CasesWords.outcome(shown.outcome) {
                update(CasesWords.closedWith(ended), at: shown.history.last(where: { $0.status == "closed" })?.at, color: .gray, id: "case.update.closed")
            }
            ForEach(shown.messages) { message in
                messageRow(message)
            }
            if shown.status == "closed" || messagesClosed {
                Label(CasesWords.messagesClosed, systemImage: "lock")
                    .foregroundStyle(.secondary)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(CasesWords.messagesClosed)
                    .accessibilityIdentifier("case.messages.closed")
            } else if shown.isOpen {
                field
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20))
    }

    private func update(_ words: String, at: Date?, color: Color, id: String) -> some View {
        let when = at.map { PostCard.age(of: $0, now: world.now()) }
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(words)
                .font(.subheadline)
            Spacer(minLength: 8)
            if let when {
                Text(when)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([words, when ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityIdentifier(id)
    }

    /// One message: who wrote it (the reader's own "You", the reporter's
    /// "The reporter", anyone else's their name in the app), when, and the
    /// words.
    private func messageRow(_ message: CatCase.Message) -> some View {
        let who = message.mine ? CasesWords.you
            : message.from == "reporter" ? CasesWords.theReporter
            : (message.name ?? CasesWords.someoneWhoLeft)
        let when = message.at.map { PostCard.age(of: $0, now: world.now()) }
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Circle()
                .fill(message.mine ? Color.orange : Color.secondary)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(who)
                    .font(.subheadline.weight(.semibold))
                Text(message.text)
                    .font(.subheadline)
            }
            Spacer(minLength: 8)
            if let when {
                Text(when)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(message.mine ? "mine" : "")
        .accessibilityIdentifier("case.message.\(message.id)")
    }

    /// A message, up to the server's length, and "Send".
    @ViewBuilder private var field: some View {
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
                .buttonStyle(.glassProminent)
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

    // MARK: The bottom

    /// Pinned above the tab bar. Someone else's open case: "I can help" and
    /// "The cat is OK", and how many say so. One's own: where it stands.
    /// An admin: "Close…" too. A closed case of someone else's: nothing.
    @ViewBuilder private func bottom(_ shown: CatCase) -> some View {
        let others = shown.isOpen && !shown.mine
        let closable = shown.isOpen && admin
        if others || shown.mine || closable || said != nil {
            VStack(spacing: 10) {
                if shown.mine {
                    standing(shown)
                }
                if others {
                    HStack(spacing: 10) {
                        Button {
                            Task { await going(shown) }
                        } label: {
                            HStack(spacing: 6) {
                                Text(shown.goingByMe ? CasesWords.imGoing : HelpWords.canHelp)
                                if acting == .going {
                                    ProgressView()
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(.red)
                        .controlSize(.large)
                        .accessibilityIdentifier("case.going")
                        Button {
                            Task { await ok(shown) }
                        } label: {
                            HStack(spacing: 6) {
                                Text(shown.okByMe ? CasesWords.youSaidOK : CasesWords.catIsOK)
                                if acting == .ok {
                                    ProgressView()
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.large)
                        .accessibilityIdentifier("case.ok")
                    }
                    Text(CasesWords.okCount(shown.ok.count))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("case.ok-count")
                }
                if closable {
                    Button {
                        said = nil
                        closeAsked = true
                    } label: {
                        HStack(spacing: 6) {
                            Text(CasesWords.closeAsk)
                            if acting == .close {
                                ProgressView()
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.large)
                    .accessibilityIdentifier("case.close-ask")
                }
                if let said {
                    Label(said, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(said)
                        .accessibilityIdentifier("case.said")
                }
            }
            .disabled(acting != nil)
            .padding(.horizontal)
            .padding(.vertical, 10)
        }
    }

    /// The reporter's own case: where it stands. Nobody has looked for two
    /// hours: plainly, with the number to call (CA4). Never that help is
    /// coming.
    @ViewBuilder private func standing(_ shown: CatCase) -> some View {
        if shown.overdue {
            VStack(alignment: .leading, spacing: 6) {
                Label(CasesWords.overdue, systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                    .foregroundStyle(.orange)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(CasesWords.overdue)
                    .accessibilityIdentifier("case.overdue")
                if let call = shown.call {
                    Text(CasesWords.overdueCall)
                        .font(.subheadline)
                        .accessibilityIdentifier("case.overdue-call")
                    CallButton(number: call.number, label: call.label, openURL: openURL)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20))
        } else if shown.status == "sent" {
            VStack(alignment: .leading, spacing: 6) {
                Text(justSent ? CasesWords.sentNow : CasesWords.notLooked)
                    .font(.headline)
                    .accessibilityIdentifier("case.not-looked")
                if let call = shown.call {
                    CallButton(number: call.number, label: call.label, openURL: openURL)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20))
        } else if let words = shown.status == "closed" ? state(shown) : CasesWords.status(shown.status) {
            Label(words, systemImage: CasesWords.symbol(shown.status))
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(words)
                .accessibilityIdentifier("case.where")
        }
    }

    // MARK: Reading and acting

    private func load() async {
        do {
            let read = try await world.backend.catCase(id: caseId)
            phase = .loaded(read)
            world.trail.mark("case: shown")
        } catch {
            world.trail.mark("case: not loaded (\((error as? ApiError)?.status ?? 0))")
            if FeedModel.signInEnded(error) { return }
            if (error as? ApiError)?.status == 404 {
                gone()
                return
            }
            // A page on screen stays when a pull fails.
            if case .loaded = phase { return }
            phase = .failed
        }
    }

    /// The case is gone: said, and OK goes back.
    private func gone() {
        phase = .gone
        goneShown = true
        world.trail.mark("case: gone")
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

    /// One action on the case: the terms first, then the call; the page
    /// shows the case as the answer carries it. `closed` reads the case
    /// again and says it is closed; `gone` says it was deleted; anything
    /// else is said in words and changes nothing on screen.
    private func act(_ action: Action, mark: String, _ send: () async throws -> CatCase) async {
        guard acting == nil else { return }
        notice = nil
        said = nil
        guard await termsFirst(say: { said = $0 }) else { return }
        acting = action
        defer { acting = nil }
        do {
            phase = .loaded(try await send())
            world.trail.mark(mark)
        } catch {
            if FeedModel.signInEnded(error) { return }
            let refusal = error as? ApiError
            world.trail.mark("case: not changed (\(refusal?.code ?? "\(refusal?.status ?? 0)"))")
            switch refusal?.code {
            case "closed":
                if let current = refusal?.current {
                    phase = .loaded(current)
                }
                await load()
                notice = CasesWords.isClosed
            case "gone":
                gone()
            case "terms_required":
                termsChanged = true
                said = CasesWords.notMoved(code: refusal?.code, message: "")
            default:
                said = CasesWords.notMoved(code: refusal?.code, message: refusal?.message ?? CasesWords.tryAgain)
            }
        }
    }

    /// "I can help" (`PUT …/going`), or "I'm going" taken back (`DELETE`).
    private func going(_ shown: CatCase) async {
        let on = !shown.goingByMe
        await act(.going, mark: on ? "case: going" : "case: not going") {
            try await world.backend.going(caseId: caseId, on: on)
        }
    }

    /// "The cat is OK" (`PUT …/ok`), or taken back (`DELETE`).
    private func ok(_ shown: CatCase) async {
        let on = !shown.okByMe
        await act(.ok, mark: on ? "case: ok said" : "case: ok taken back") {
            try await world.backend.catIsOK(caseId: caseId, on: on)
        }
    }

    /// An admin's "Close…" (`PUT …/status`).
    private func close(_ outcome: String) async {
        await act(.close, mark: "case: closed by an admin") {
            try await world.backend.closeCase(id: caseId, outcome: outcome)
        }
    }

    /// "Delete my case" (`DELETE /cases/{caseId}`), asked once more first:
    /// the page goes back where it came from.
    private func delete() async {
        guard acting == nil else { return }
        said = nil
        acting = .delete
        defer { acting = nil }
        do {
            try await world.backend.deleteCase(id: caseId)
            world.trail.mark("case: deleted")
            dismiss()
        } catch {
            if FeedModel.signInEnded(error) { return }
            let refusal = error as? ApiError
            world.trail.mark("case: not deleted (\(refusal?.code ?? "\(refusal?.status ?? 0)"))")
            if refusal?.code == "gone" {
                dismiss()
                return
            }
            said = CasesWords.notDeleted(refusal?.message ?? CasesWords.tryAgain)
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
            case "gone":
                gone()
            case "terms_required":
                termsChanged = true
                messageSaid = CasesWords.messageRefused(code: refusal?.code, message: refusal?.message ?? "")
            default:
                messageSaid = CasesWords.messageRefused(code: refusal?.code, message: refusal?.message ?? CasesWords.tryAgain)
            }
        }
    }
}

/// "Close…": an admin's, how the case ended, one of the server's outcomes,
/// "The cat is OK" first. "A false report" asks once more before it is
/// sent: it counts against the person who reported it.
struct CloseCaseSheet: View {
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
