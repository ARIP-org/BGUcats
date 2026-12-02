import SwiftUI

/// The first screen: decided by who is signed in. A launch is never a
/// blank screen: every state here says what it is.
struct RootView: View {
    let world: World
    @ObservedObject var session: Session

    var body: some View {
        Group {
            switch session.phase {
            case .starting:
                StartingView()
            case .signedOut(let note):
                SignInView(world: world, session: session, note: note)
            case .failed(let why):
                FailedView(world: world, session: session, why: why)
            case .signedIn(let me):
                TabsView(world: world, session: session, me: me)
            }
        }
        .task {
            await session.load()
            world.trail.mark("start: ready")
        }
        .preferredColorScheme(world.look)
    }
}

/// While the account is being read. A call gives up after twenty seconds,
/// so this never stays for ever.
struct StartingView: View {
    var body: some View {
        ProgressView("Loading…")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Signed in, and the account could not be read: says why, and offers the
/// three things that can help.
struct FailedView: View {
    let world: World
    @ObservedObject var session: Session
    let why: String

    var body: some View {
        NavigationStack {
            ContentUnavailableView {
                Label("The app could not start", systemImage: "wifi.exclamationmark")
            } description: {
                Text(why)
            } actions: {
                Button("Try again") {
                    Task { await session.load() }
                }
                .buttonStyle(.glassProminent)
                .accessibilityIdentifier("start.retry")
                NavigationLink("App info") {
                    AppInfoView(world: world)
                }
                Button("Sign out", role: .destructive) {
                    session.signOut()
                }
            }
        }
    }
}

/// The three tabs of the design (docs/ui-v4-spec.md, §3): Feed, Scan and
/// Social. The bar is the system's own, so its glass is iOS's and follows
/// the phone's settings (transparency, contrast, text size), and it
/// shrinks to one circle as a screen scrolls down. Scan is an action, not
/// a place: it opens the camera over everything, a task with an end, and
/// the tab that was open stays selected under it. The cats' gallery is
/// pushed from Feed; Profile, Friends and Add friends from Social.
enum AppTab: String, CaseIterable {
    case feed, scan, social
}

/// One opening of Scan's cover, and the mode it opens in: a case's
/// photos, or a new post from Feed's "+" (photos chosen first).
struct ScanOpening: Identifiable {
    let id = UUID()
    let asCase: Bool
    var compose = false
}

struct TabsView: View {
    let world: World
    @ObservedObject var session: Session
    let me: Me
    @State private var tab: AppTab = .feed
    /// Scan, open over the tabs: in its case mode when "Report emergency"
    /// opened it. One value, read by the cover as it opens: a second
    /// `@State` read inside an `isPresented:` cover was the value before
    /// the tap, and Scan opened outside its case mode (the walk,
    /// 2026-12-02).
    @State private var scanning: ScanOpening?

    var body: some View {
        // Scan opens the camera over the cats' gallery: the tab is chosen
        // under it, so closing the camera lands on the gallery (the owner,
        // 2026-12-02), not on the empty page it used to show. Tapped
        // again, the tab opens the camera again.
        TabView(selection: Binding(get: { tab }, set: { chosen in
            if chosen == .scan {
                scanning = ScanOpening(asCase: false)
            }
            tab = chosen
        })) {
            Tab("Feed", systemImage: "pawprint.fill", value: AppTab.feed) {
                FeedView(world: world, session: session, me: me) { asCase in
                    // "+" on Feed: a new post, its photos chosen first;
                    // "Report emergency": the camera in its case mode.
                    scanning = ScanOpening(asCase: asCase, compose: !asCase)
                    world.trail.mark(asCase ? "feed: report emergency" : "feed: new post")
                }
            }
            Tab("Scan", systemImage: "camera.fill", value: AppTab.scan) {
                CatsView(world: world, session: session)
            }
            Tab("Social", systemImage: "person.2.fill", value: AppTab.social) {
                SocialView(world: world, session: session, me: me)
            }
        }
        .tint(.orange)
        .tabBarMinimizeBehavior(.onScrollDown)
        .fullScreenCover(item: $scanning) { opening in
            // The terms are asked over the camera too: a dialog of the
            // tabs' cannot show while the cover is up.
            ScanView(world: world, session: session, asCase: opening.asCase, compose: opening.compose)
                .termsDialog(session)
        }
        .onChange(of: tab) { _, opened in
            world.trail.mark("tab: \(opened.rawValue)")
        }
        // Photos left waiting by the last launch go on now, with no tap.
        .task {
            world.outbox.open()
        }
        // Over whichever tab asked: the terms before the first write.
        .termsDialog(session)
    }
}

/// A tab whose screen is not built: it says so, in the system's own words
/// for an empty place.
struct NotBuiltYet: View {
    let title: LocalizedStringKey
    let symbol: String

    var body: some View {
        NavigationStack {
            ContentUnavailableView(
                "Not built yet",
                systemImage: symbol,
                description: Text("This screen is being rewritten for iPhone. Until it is here, the app on the home screen has it.")
            )
            .navigationTitle(title)
        }
    }
}
