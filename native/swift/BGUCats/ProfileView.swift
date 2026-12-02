import PhotosUI
import SwiftUI
import UIKit

/// Profile (docs/ui-v4-spec.md, §16a; the web app's `Profile` in
/// web/social/home.js, and its words), pushed from Social's pill with the
/// tab bar still there: the profile photo, 104 pt, with a glass pencil on
/// it, taken with the camera, chosen, replaced or removed from its menu;
/// the display name as a large title and "@username", each typed in
/// place; the counters (Cats, Posts, opening My posts, and Friends,
/// opening the friends page); the cats met; My proposals and the cases'
/// rows; the settings with the system's coloured tiles (Language,
/// Appearance, Privacy with Blocked people, App info); Sign out, and
/// Delete account last. The system's own `List`, fields, menu, camera,
/// picker and alerts.
struct ProfileView: View {
    let world: World
    @ObservedObject var session: Session
    /// The account when the page was opened; the page follows the session.
    private let opening: Me
    @StateObject private var model: ProfileModel

    /// What the fields hold while they are typed in.
    @State private var name: String
    @State private var username: String
    @FocusState private var focus: ProfileModel.Field?
    /// The field whose change is on its way: "done" and leaving the field
    /// both commit, and only the first one sends.
    @State private var sending: ProfileModel.Field?
    /// The other field, finished while one was on its way: it is sent
    /// when that one is answered, not dropped.
    @State private var waiting: ProfileModel.Field?
    /// The username the server last refused: leaving the field with it
    /// still typed does not ask again (it counts against ten a day).
    @State private var refusedUsername: String?
    /// The confirmation before the account goes.
    @State private var deleteAsked = false
    /// The system's photo picker is up, and what was chosen in it.
    @State private var picking = false
    @State private var picked: PhotosPickerItem?
    /// The system's camera is up, for "Take photo".
    @State private var camera = false
    /// The confirmation before the photo is removed.
    @State private var removeAsked = false
    /// Under UI tests: how many drawn pictures were handed out.
    @State private var drawn = 0
    /// The member's posts and how many friends they have, read each time
    /// the page shows; nil until they come, and the counter says "–".
    @State private var mine: [Post]?
    @State private var friendCount: Int?
    /// The pages the counters and "Cats met" open.
    @State private var showsPosts = false
    @State private var showsFriends = false
    @State private var showsCatsMet = false
    /// The volunteers' switch as shown: it moves at once, and goes back if
    /// the server refuses.
    @State private var alerts: Bool
    @State private var alertsSending = false
    @State private var alertsSaid: String?

    init(world: World, session: Session, me: Me) {
        self.world = world
        self.session = session
        self.opening = me
        _model = StateObject(wrappedValue: ProfileModel(world: world, session: session))
        _name = State(initialValue: me.displayName)
        _username = State(initialValue: me.username ?? "")
        _alerts = State(initialValue: (session.me ?? me).caseAlerts)
    }

    /// The account as the server last answered.
    private var me: Me {
        session.me ?? opening
    }

    var body: some View {
        List {
            Section {
                header
            }
            .listRowBackground(Color.clear)

            Section {
                counters
            }

            if me.catsMet > 0 || !metCats.isEmpty {
                Section {
                    catsMetRow
                } header: {
                    Button {
                        showsCatsMet = true
                    } label: {
                        HStack(spacing: 4) {
                            Text(ProfileWords.catsMet)
                                .font(.headline)
                            Image(systemName: "chevron.right")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .foregroundStyle(Color.primary)
                    }
                    .buttonStyle(.plain)
                    .textCase(nil)
                    .accessibilityIdentifier("profile.cats-met")
                }
            }

            // What the member sent: the new cats proposed, and their cases,
            // open and closed, while the account has cases (`GET /me`'s
            // `cases.open`, H7). Every open case is on Feed's Help needed:
            // no list of them here.
            Section {
                NavigationLink {
                    MyProposalsView(world: world, session: session)
                } label: {
                    SettingsRow(title: MyProposalsWords.title, symbol: "pawprint.fill", color: .orange)
                }
                .accessibilityIdentifier("row.my-proposals")
                if me.casesOpen {
                    NavigationLink {
                        MyCasesView(world: world, session: session)
                    } label: {
                        SettingsRow(title: CasesWords.myCases, symbol: "cross.case.fill", color: .red)
                    }
                    .accessibilityIdentifier("row.my-cases")
                }
            }

            // The volunteers' switch (CA13), while the account has cases:
            // the member's own, off until they turn it on.
            if me.casesOpen {
                Section {
                    Toggle(isOn: alertsBinding) {
                        SettingsRow(title: CasesWords.alertsTitle, symbol: "bell.badge.fill", color: .red)
                    }
                    .disabled(alertsSending)
                    .accessibilityIdentifier("profile.case-alerts")
                    if let alertsSaid {
                        Label(alertsSaid, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(alertsSaid)
                            .accessibilityIdentifier("profile.case-alerts.said")
                    }
                } footer: {
                    Text(CasesWords.alertsNote)
                        .accessibilityIdentifier("profile.case-alerts.note")
                }
            }

            // The settings (§16a), each with the system's coloured tile.
            // Language and Appearance have no page designed yet.
            Section {
                NavigationLink {
                    PlaceholderPage(title: ProfileWords.language, symbol: "globe")
                } label: {
                    SettingsRow(title: ProfileWords.language, symbol: "globe", color: .blue, value: ProfileWords.english)
                }
                .accessibilityIdentifier("row.language")
                NavigationLink {
                    PlaceholderPage(title: ProfileWords.appearance, symbol: "circle.lefthalf.filled")
                } label: {
                    SettingsRow(title: ProfileWords.appearance, symbol: "circle.lefthalf.filled", color: .indigo, value: appearance)
                }
                .accessibilityIdentifier("row.appearance")
                NavigationLink {
                    PrivacyView(world: world)
                } label: {
                    SettingsRow(title: ProfileWords.privacy, symbol: "hand.raised.fill", color: .blue)
                }
                .accessibilityIdentifier("row.privacy")
                NavigationLink {
                    AppInfoView(world: world)
                } label: {
                    SettingsRow(title: "App info", symbol: "info", color: .gray)
                }
                .accessibilityIdentifier("row.app-info")
            }

            Section {
                Button("Sign out", role: .destructive) {
                    session.signOut()
                }
                .accessibilityIdentifier("profile.sign-out")
            }

            Section {
                Button(role: .destructive) {
                    world.trail.mark("account: delete asked")
                    deleteAsked = true
                } label: {
                    HStack {
                        Text(ProfileWords.deleteAccount)
                        if model.deleting {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(model.deleting)
                .accessibilityIdentifier("profile.delete-account")
            }
        }
        .navigationTitle("Profile")
        .navigationBarTitleDisplayMode(.inline)
        // Up anywhere brings the tab bar back.
        .scrollMovesTabBar()
        .navigationDestination(isPresented: $showsPosts) {
            MyPostsView(world: world, session: session)
        }
        .navigationDestination(isPresented: $showsFriends) {
            FriendsView(world: world, session: session)
        }
        .navigationDestination(isPresented: $showsCatsMet) {
            PlaceholderPage(title: ProfileWords.catsMet, symbol: "cat")
        }
        // The system's confirmation, with the plan's sentence (D14).
        // Deleting asks no terms: the API needs none for it.
        .alert(ProfileWords.deleteTitle, isPresented: $deleteAsked) {
            Button(ProfileWords.deleteAccount, role: .destructive) {
                Task { await model.deleteAccount() }
            }
            Button("Cancel", role: .cancel) {
                world.trail.mark("account: delete cancelled")
            }
        } message: {
            Text(ProfileWords.deleteBody)
        }
        // Removing the photo asks first, with the system's alert. It
        // asks no terms: the API needs none for it.
        .alert(ProfileWords.photoRemoveTitle, isPresented: $removeAsked) {
            Button(ProfileWords.photoRemove, role: .destructive) {
                Task { await model.removePhoto() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(ProfileWords.photoRemoveBody)
        }
        // The camera the scan uses, front first: what it hands over
        // goes the way a chosen picture goes. Cancel changes nothing.
        .fullScreenCover(isPresented: $camera) {
            CameraView(front: true, took: { image in
                world.trail.mark("profile photo: taken")
                Task { await model.takePhoto(image) }
            }, cancelled: {
                world.trail.mark("profile photo: camera cancelled")
            }, close: {
                camera = false
            })
            .ignoresSafeArea()
        }
        .alert("That did not work", isPresented: noteShown) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.note ?? "")
        }
        // The counters, each time the page shows: back from My posts or
        // Friends, what changed there is counted.
        .task {
            if let page = try? await world.backend.myPosts() {
                mine = page.posts
            }
            if let people = try? await world.backend.friends(period: .all) {
                friendCount = people.filter { !$0.me }.count
            }
        }
        // The account as the server answered: the fields follow, but never
        // under a finger that is typing in one.
        .onChange(of: me) { _, now in
            if !alertsSending {
                alerts = now.caseAlerts
            }
            if focus != .name {
                name = now.displayName
            }
            if focus != .username && model.usernameNote == nil {
                username = now.username ?? ""
            }
        }
        .onChange(of: focus) { left, _ in
            if let left {
                commit(left)
            }
        }
        // The system's picker: images only, and it needs no permission.
        .photosPicker(isPresented: $picking, selection: $picked, matching: .images)
        .onChange(of: picked) { _, item in
            guard let item else { return }
            picked = nil
            Task {
                // Nil when the phone cannot hand the picture over (not on
                // this phone yet, or not a picture): said, nothing sent.
                let file = try? await item.loadTransferable(type: Data.self)
                await model.choosePhoto(file)
            }
        }
    }

    /// The photo, the name as a large title and "@username" under it, both
    /// typed in place, and what the server said of each. One element for
    /// VoiceOver and the walk, saying who is signed in, with the fields and
    /// the photo's menu inside it.
    private var header: some View {
        VStack(spacing: 8) {
            photoMenu
                .padding(.bottom, 4)
            nameField
            usernameField
            photoNotes
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(me.username.map { "\(me.displayName), @\($0)" } ?? me.displayName)
        .accessibilityIdentifier("profile.me")
    }

    /// Cats, Posts and Friends, three equal columns; Posts opens My posts
    /// and Friends the friends page.
    private var counters: some View {
        HStack(spacing: 0) {
            counter(ProfileWords.cats, me.catsMet)
                .accessibilityIdentifier("profile.cats")
            Divider()
            Button {
                showsPosts = true
            } label: {
                counter(ProfileWords.posts, mine?.count)
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("row.my-posts")
            Divider()
            Button {
                showsFriends = true
            } label: {
                counter(FriendsWords.title, friendCount)
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("row.friends")
        }
        .padding(.vertical, 6)
    }

    private func counter(_ title: String, _ value: Int?) -> some View {
        VStack(spacing: 2) {
            Text(value.map { "\($0)" } ?? "–")
                .font(.title2.bold())
                .monospacedDigit()
                .foregroundStyle(Color.primary)
            Text(title)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value.map { "\($0)" } ?? "")
    }

    /// The cats the member's own posts are of, newest first, once each.
    private var metCats: [MetCat] {
        var seen = Set<String>()
        var cats: [MetCat] = []
        for post in mine ?? [] {
            guard let cat = post.catName, !seen.contains(cat) else { continue }
            seen.insert(cat)
            cats.append(MetCat(name: cat, photo: post.photos.first?.thumb))
        }
        return cats
    }

    /// A row of round photos with names, the last "+N" for the cats met
    /// that are not in it.
    private var catsMetRow: some View {
        let shown = Array(metCats.prefix(4))
        let more = max(me.catsMet - shown.count, 0)
        return HStack(alignment: .top, spacing: 12) {
            ForEach(shown) { cat in
                VStack(spacing: 6) {
                    PhotoView(url: cat.photo, photos: world.photos)
                        .frame(width: 56, height: 56)
                        .clipShape(Circle())
                    Text(cat.name)
                        .font(.caption)
                        .lineLimit(1)
                }
                .frame(width: 60)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(cat.name)
            }
            if more > 0 {
                Circle()
                    .fill(Color(.tertiarySystemFill))
                    .frame(width: 56, height: 56)
                    .overlay {
                        Text("+\(more)")
                            .font(.subheadline.weight(.semibold))
                    }
                    .frame(width: 60)
                    .accessibilityLabel("+\(more)")
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }

    /// The Settings app's look for a setting.
    private var appearance: String {
        switch world.look {
        case .some(.dark): ProfileWords.dark
        case .some(.light): ProfileWords.light
        default: ProfileWords.system
        }
    }

    /// The photo at the top, and the system's menu on it, in the web app's
    /// order: "Take photo" (on a phone with a camera, or with drawn photos),
    /// "Choose from library", and "Remove photo" when there is one.
    private var photoMenu: some View {
        Menu {
            Section(ProfileWords.photoMenu) {
                if world.drawn || CameraView.available {
                    Button {
                        take()
                    } label: {
                        Label(ProfileWords.photoTake, systemImage: "camera")
                    }
                }
                Button {
                    choose()
                } label: {
                    Label(ProfileWords.photoChoose, systemImage: "photo.on.rectangle")
                }
                if me.avatar != nil {
                    Button(role: .destructive) {
                        removeAsked = true
                    } label: {
                        Label(ProfileWords.photoRemove, systemImage: "trash")
                    }
                }
            }
        } label: {
            AvatarView(
                person: Person(userId: me.userId, username: me.username, displayName: me.displayName, avatar: me.avatar),
                photos: world.photos,
                size: 104
            )
            .overlay {
                if model.photoBusy {
                    Circle()
                        .fill(.black.opacity(0.35))
                    ProgressView()
                        .tint(.white)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "pencil")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.primary)
                    .frame(width: 34, height: 34)
                    .glassEffect(.regular, in: .circle)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.borderless)
        .disabled(model.photoBusy)
        .accessibilityLabel(ProfileWords.photoChange)
        .accessibilityValue(photoState)
        .accessibilityIdentifier("profile.photo")
    }

    /// What the photo is, for VoiceOver and the walk.
    private var photoState: String {
        if me.avatar == nil {
            return "no photo"
        }
        return me.avatarPending ? "photo, being checked" : "photo"
    }

    /// Under the photo: why the last one was refused, in the web app's
    /// words, with "Try again" when sending it failed; that it was saved
    /// or removed; and while the new one waits to be checked, the web
    /// app's sentence.
    @ViewBuilder private var photoNotes: some View {
        if let note = model.photoNote {
            Text(note)
                .font(.footnote)
                .foregroundStyle(.red)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("profile.photo-note")
            if model.photoRetry {
                Button("Try again") {
                    Task { await model.sendPhoto() }
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("profile.photo-retry")
            }
        }
        if let said = model.photoSaid {
            Text(said)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("profile.photo-said")
        }
        if me.avatarPending {
            Text(ProfileWords.photoChecking)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("profile.photo-pending")
        }
    }

    /// "Take photo": the system's camera, or under UI tests (the simulator
    /// has none) a drawn picture as a camera writes it, made-up EXIF and all.
    private func take() {
        world.trail.mark("profile photo: camera")
        if world.drawn {
            drawn += 1
            let file = DrawnPhotos.cameraFile("avatar \(drawn)")
            world.trail.mark("profile photo: taken")
            Task { await model.choosePhoto(file) }
        } else {
            camera = true
        }
    }

    /// "Choose from library": the system's picker, or under UI tests (where
    /// there is none to drive) a drawn picture with made-up EXIF in it.
    private func choose() {
        if world.drawn {
            drawn += 1
            let file = DrawnPhotos.cameraFile("avatar \(drawn)")
            Task { await model.choosePhoto(file) }
        } else {
            picking = true
        }
    }

    /// The display name, a large title, typed in place: a tap on it edits
    /// it. Under it, while the new one waits to be checked, the web app's
    /// sentence, or why it was refused.
    @ViewBuilder private var nameField: some View {
        TextField(ProfileWords.namePlaceholder, text: $name)
            .font(.largeTitle.bold())
            .multilineTextAlignment(.center)
            .textContentType(.nickname)
            .textInputAutocapitalization(.words)
            .submitLabel(.done)
            .focused($focus, equals: .name)
            .onSubmit { commit(.name) }
            .onChange(of: name) { _, now in
                if now.count > ProfileModel.nameLimit {
                    name = String(now.prefix(ProfileModel.nameLimit))
                }
            }
            .accessibilityLabel(ProfileWords.nameLabel)
            .accessibilityIdentifier("profile.name")
        if let note = model.nameNote {
            Text(note)
                .font(.footnote)
                .foregroundStyle(.red)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("profile.name-note")
        } else if me.namePending {
            Text(ProfileWords.nameChecking)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("profile.name-pending")
        }
    }

    /// "@username", typed in place; under it, why it was refused, in the
    /// web app's words, with the field keeping what was typed.
    @ViewBuilder private var usernameField: some View {
        HStack(spacing: 0) {
            Text(verbatim: "@")
                .accessibilityHidden(true)
            TextField(ProfileWords.username, text: $username)
                .fixedSize()
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($focus, equals: .username)
                .onSubmit { commit(.username) }
                .onChange(of: username) { _, now in
                    if now.count > ProfileModel.usernameLimit {
                        username = String(now.prefix(ProfileModel.usernameLimit))
                    }
                }
                .accessibilityIdentifier("profile.username")
        }
        .font(.headline)
        .foregroundStyle(.secondary)
        if let note = model.usernameNote {
            Text(note)
                .font(.footnote)
                .foregroundStyle(.red)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("profile.username-note")
        } else if model.usernameSaved {
            Text(ProfileWords.usernameSaved)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("profile.username-saved")
        }
    }

    /// A field is done with: its text cleaned as the web app's `TextRow`
    /// does, and sent if it changed. Nothing typed, or the same again,
    /// puts back what the account says. A name refused does too; a
    /// username refused stays as typed, under its reason.
    private var alertsBinding: Binding<Bool> {
        Binding(get: { alerts }, set: { on in
            Task { await setAlerts(on) }
        })
    }

    /// `PATCH /me` `{caseAlerts}`. A failure puts the switch back and says
    /// so.
    private func setAlerts(_ on: Bool) async {
        guard !alertsSending else { return }
        alerts = on
        alertsSaid = nil
        alertsSending = true
        defer { alertsSending = false }
        do {
            let now = try await world.backend.setCaseAlerts(on)
            alerts = now.caseAlerts
            session.update(now)
            world.trail.mark(now.caseAlerts ? "profile: case alerts on" : "profile: case alerts off")
        } catch {
            if FeedModel.signInEnded(error) { return }
            alerts = !on
            alertsSaid = CasesWords.alertsFailed
            let status = (error as? ApiError)?.status ?? 0
            world.trail.mark("profile: case alerts not changed (\(status))")
        }
    }

    private func commit(_ field: ProfileModel.Field) {
        guard sending == nil else {
            // The same field again ("done", then leaving it) sends nothing
            // more; the other one waits for the first answer.
            if sending != field {
                waiting = field
            }
            return
        }
        // The account as the server last answered: a field that waited is
        // compared with what the first change left, not with what was
        // drawn when it started.
        let account = session.me ?? me
        let typed = ProfileModel.clean(field == .name ? name : username)
        let now = field == .name ? account.displayName : (account.username ?? "")
        guard !typed.isEmpty, typed != now else {
            if field == .name {
                name = now
                model.nameNote = nil
            } else {
                username = now
                model.usernameNote = nil
            }
            return
        }
        if field == .username && typed == refusedUsername {
            return
        }
        sending = field
        Task {
            let saved = await model.save(field, typed)
            sending = nil
            if field == .name && !saved {
                // Refused, or the terms declined: as it was before.
                name = session.me?.displayName ?? now
            }
            if field == .username {
                refusedUsername = saved || model.usernameNote == nil ? nil : typed
            }
            if let next = waiting {
                waiting = nil
                commit(next)
            }
        }
    }

    private var noteShown: Binding<Bool> {
        Binding(get: { model.note != nil }, set: { shown in
            if !shown {
                model.note = nil
            }
        })
    }
}

/// A row of the settings: the system's coloured tile with its symbol,
/// the title, and the value when there is one, as the Settings app draws
/// them.
struct SettingsRow: View {
    let title: String
    let symbol: String
    let color: Color
    var value: String?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 29, height: 29)
                .background(color, in: RoundedRectangle(cornerRadius: 7))
                .accessibilityHidden(true)
            Text(title)
                .foregroundStyle(Color.primary)
            Spacer(minLength: 8)
            if let value {
                Text(value)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// A page the design has not drawn yet (docs/ui-v4-spec.md, §17): its
/// title and nothing else, in the system's words for an empty place.
struct PlaceholderPage: View {
    let title: String
    let symbol: String

    var body: some View {
        ContentUnavailableView(title, systemImage: symbol, description: Text(ProfileWords.notDesigned))
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// Privacy, from Profile's settings: Blocked people.
private struct PrivacyView: View {
    let world: World

    var body: some View {
        List {
            Section {
                NavigationLink {
                    BlockedView(world: world)
                } label: {
                    SettingsRow(title: BlockedWords.listTitle, symbol: "hand.raised.fill", color: .red)
                }
                .accessibilityIdentifier("row.blocked")
            }
        }
        .navigationTitle(ProfileWords.privacy)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A cat in Profile's "Cats met": its name and a photo of it from one of
/// the member's posts.
private struct MetCat: Identifiable {
    let name: String
    let photo: URL?

    var id: String { name }
}

/// The web app's words for the profile (web/i18n/en.json), and the plan's
/// for deleting an account (docs/app-plan/DECISIONS.md, D14), which the
/// web app does not have yet. A Linux test holds them to both.
enum ProfileWords {
    static let name = "Name"
    static let nameLabel = "Display name"
    static let namePlaceholder = "Your name"
    static let nameChecking = "Others see your new name once it has been checked."
    static let nameLimit = "That's enough name changes for today. Try again tomorrow."
    static let username = "Username"
    static let usernameSaved = "Username saved"
    static let usernameTaken = "That username is taken. Try another."
    static let usernameRule = "A username is 3 to 20 letters a-z, digits, dots or underscores."
    static let usernameLimit = "That's enough username changes for today. Try again tomorrow."
    static let myPosts = "My posts"
    static let photoChange = "Change profile photo"
    static let photoMenu = "Profile photo"
    static let photoTake = "Take photo"
    static let photoChoose = "Choose from library"
    static let photoSaved = "Photo saved"
    static let photoRemove = "Remove photo"
    static let photoRemoved = "Photo removed"
    static let photoChecking = "Others see your new photo once it has been checked."
    static let photoLimit = "That's enough photo changes for today. Try again tomorrow."
    static let photoBad = "That picture could not be used. Try another one."
    /// The web app removes with no question; the issue asks for the
    /// system's confirmation, in these words.
    static let photoRemoveTitle = "Remove your profile photo?"
    static let photoRemoveBody = "Everyone will see your initial instead."
    static let deleteAccount = "Delete account"
    static let deleteTitle = "Delete your account?"
    static let deleteBody = "Your posts, badges, points and friends will be removed for good. The cat photos you took stay with the cats' records, with nothing left that points to you."
    /// The design's words for the page (docs/ui-v4-spec.md, §16a), which
    /// the web app does not have.
    static let cats = "Cats"
    static let posts = "Posts"
    static let catsMet = "Cats met"
    static let language = "Language"
    static let english = "English"
    static let appearance = "Appearance"
    static let system = "System"
    static let dark = "Dark"
    static let light = "Light"
    static let privacy = "Privacy"
    static let notDesigned = "This page is not designed yet."
}

/// What the profile sends, and what it says when the server refuses.
@MainActor
final class ProfileModel: ObservableObject {
    enum Field: String {
        case name, username
    }

    /// The server's limits (`NAME_MAX` in src/app/handler.py, and the
    /// username's rule), as the web app's fields hold them.
    static let nameLimit = 30
    static let usernameLimit = 20

    /// Why the last name or username was refused, in the web app's words.
    @Published var nameNote: String?
    @Published var usernameNote: String?
    @Published private(set) var usernameSaved = false
    /// Something else that failed (deleting the account), in words.
    @Published var note: String?
    @Published private(set) var deleting = false
    /// The profile photo: a picture is being made ready or sent; why the
    /// last one failed, in words; whether "Try again" can send it again;
    /// and that it was removed.
    @Published private(set) var photoBusy = false
    @Published private(set) var photoNote: String?
    @Published private(set) var photoRetry = false
    @Published private(set) var photoSaid: String?
    /// The picture made ready and not yet taken by the server, for "Try
    /// again"; and where it was to go, while that may still be used.
    private var ready: Data?
    private var started: AvatarStart?

    private let world: World
    private let session: Session

    init(world: World, session: Session) {
        self.world = world
        self.session = session
    }

    /// Runs of spaces as one, none at either end (`TextRow` in the web app).
    static func clean(_ typed: String) -> String {
        typed.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Sends a new name or username, the terms first, as every write: a
    /// "no" sends nothing. True when the server took it; the account it
    /// answers is the session's at once.
    func save(_ field: Field, _ typed: String) async -> Bool {
        setNote(field, nil)
        usernameSaved = false
        // `changed`: refused for the terms although the account said they
        // were accepted; the account is read again and the person asked.
        var changed = false
        while true {
            do {
                guard try await session.termsFirst(changed: changed) else { return false }
            } catch {
                if FeedModel.signInEnded(error) { return false }
                setNote(field, (error as? ApiError)?.message ?? "Try again.")
                return false
            }
            do {
                let now: Me
                if field == .name {
                    now = try await world.backend.rename(typed)
                } else {
                    now = try await world.backend.chooseUsername(typed)
                }
                session.update(now)
                world.trail.mark("profile: \(field.rawValue) saved")
                usernameSaved = field == .username
                return true
            } catch {
                let refusal = error as? ApiError
                let why = refusal?.code ?? refusal.map { "\($0.status)" } ?? "no answer"
                world.trail.mark("profile: \(field.rawValue) refused (\(why))")
                if FeedModel.signInEnded(error) { return false }
                if refusal?.code == "terms_required" && !changed {
                    changed = true
                    continue
                }
                setNote(field, ProfileModel.words(field, refusal))
                return false
            }
        }
    }

    /// A refusal in the web app's words (`said` in its `Profile`), never
    /// its code; any other, the server's own sentence.
    static func words(_ field: Field, _ refusal: ApiError?) -> String {
        switch refusal?.code ?? "" {
        case "rate_limited": field == .name ? ProfileWords.nameLimit : ProfileWords.usernameLimit
        case "name_taken": ProfileWords.usernameTaken
        case "bad_username": ProfileWords.usernameRule
        default: refusal?.message ?? "Try again."
        }
    }

    private func setNote(_ field: Field, _ words: String?) {
        switch field {
        case .name: nameNote = words
        case .username: usernameNote = words
        }
    }

    /// A picture chosen (the file as the picker handed it over; nil when it
    /// could not): made ready on the phone, away from the screen's thread,
    /// then sent. One the phone cannot open says so and sends nothing.
    func choosePhoto(_ file: Data?) async {
        guard !photoBusy else { return }
        world.trail.mark("avatar: chosen")
        photoNote = nil
        photoRetry = false
        photoSaid = nil
        ready = nil
        started = nil
        photoBusy = true
        let made: Data?
        if let file {
            made = await Task.detached(priority: .userInitiated) { try? Avatar.ready(file) }.value
        } else {
            made = nil
        }
        photoBusy = false
        guard let made else {
            world.trail.mark("avatar: could not be read")
            photoNote = ProfileWords.photoBad
            return
        }
        let kb = Int((Double(made.count) / 1000).rounded())
        world.trail.mark("avatar: made ready, \(kb) KB")
        ready = made
        await sendPhoto()
    }

    /// A picture from the camera: written as a file (upright, as the scan
    /// writes one), away from the screen's thread, then made ready and sent
    /// exactly as a chosen one, which draws it anew so nothing the camera
    /// wrote into it leaves the phone.
    func takePhoto(_ image: UIImage) async {
        guard !photoBusy else { return }
        let file = await Task.detached(priority: .userInitiated) { Pictures.jpeg(image) }.value
        await choosePhoto(file)
    }

    /// The three calls, the terms first: where to send it, the bytes, the
    /// confirmation, whose answer is the account. Until the server has
    /// taken it the photo shown is the one from before. A refusal is said
    /// in the web app's words; a failure to reach the server or storage
    /// keeps the picture for "Try again".
    func sendPhoto() async {
        guard let jpeg = ready, !photoBusy else { return }
        photoBusy = true
        defer { photoBusy = false }
        photoNote = nil
        photoRetry = false
        // `changed`: refused for the terms although the account said they
        // were accepted; the account is read again and the person asked.
        var changed = false
        while true {
            do {
                guard try await session.termsFirst(changed: changed) else {
                    ready = nil
                    return
                }
            } catch {
                if FeedModel.signInEnded(error) { return }
                photoNote = (error as? ApiError)?.message ?? "Try again."
                photoRetry = true
                return
            }
            do {
                let target: AvatarStart
                if let kept = started {
                    target = kept
                } else {
                    target = try await world.backend.startAvatar()
                    started = target
                }
                _ = try await world.backend.uploadAvatar(jpeg, to: target.target)
                let now = try await world.backend.completeAvatar(avatarId: target.avatarId)
                session.update(now)
                ready = nil
                started = nil
                photoSaid = ProfileWords.photoSaved
                world.trail.mark("avatar: saved, being checked")
                return
            } catch {
                let refusal = error as? ApiError
                let code = refusal?.code
                if FeedModel.signInEnded(error) { return }
                if code == "terms_required" && !changed {
                    world.trail.mark("avatar: refused (terms_required)")
                    changed = true
                    continue
                }
                if code == "storage" {
                    // The upload's address may be stale: a new one next time.
                    started = nil
                }
                switch code {
                case "bad_photo", "rate_limited":
                    let why = code ?? ""
                    world.trail.mark("avatar: refused (\(why))")
                    photoNote = ProfileModel.photoWords(refusal)
                    ready = nil
                    started = nil
                default:
                    let why = (refusal?.status ?? 0) == 0 ? (code ?? "no answer") : "\(refusal?.status ?? 0)"
                    world.trail.mark("avatar: not sent (\(why))")
                    photoNote = ProfileModel.photoWords(refusal)
                    photoRetry = true
                }
                return
            }
        }
    }

    /// A refusal of the photo in the web app's words, never its code
    /// (`photoPicked` in its `Profile`); any other, the server's sentence.
    static func photoWords(_ refusal: ApiError?) -> String {
        switch refusal?.code ?? "" {
        case "bad_photo": ProfileWords.photoBad
        case "rate_limited": ProfileWords.photoLimit
        default: refusal?.message ?? "Try again."
        }
    }

    /// "Remove photo", confirmed: the account with no photo, at once.
    func removePhoto() async {
        guard !photoBusy else { return }
        photoBusy = true
        defer { photoBusy = false }
        photoNote = nil
        photoRetry = false
        photoSaid = nil
        ready = nil
        started = nil
        do {
            let now = try await world.backend.removeAvatar()
            session.update(now)
            world.trail.mark("avatar: removed")
            photoSaid = ProfileWords.photoRemoved
        } catch {
            let status = (error as? ApiError)?.status ?? 0
            world.trail.mark("avatar: remove refused (\(status))")
            if FeedModel.signInEnded(error) { return }
            photoNote = (error as? ApiError)?.message ?? "Try again."
        }
    }

    /// "Delete account", confirmed. On success the session ends and the
    /// sign-in screen says why; a refusal is said here.
    func deleteAccount() async {
        guard !deleting else { return }
        deleting = true
        defer { deleting = false }
        do {
            try await session.deleteAccount()
        } catch {
            let status = (error as? ApiError)?.status ?? 0
            world.trail.mark("account: delete refused (\(status))")
            if FeedModel.signInEnded(error) { return }
            note = (error as? ApiError)?.message ?? "Try again."
        }
    }
}
