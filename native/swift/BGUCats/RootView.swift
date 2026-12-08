import SwiftUI

/// The first screen is the camera, whoever is signed in (the owner,
/// 2026-12-08: "no loading screen, the camera opens instantly"): the
/// home, with the rest of the app a tap away (Home.swift). Nothing here
/// waits for the account.
struct RootView: View {
    let world: World
    let session: Session
    /// Made and started with the app (`BGUCatsApp`).
    let camera: CameraModel

    var body: some View {
        HomeView(world: world, session: session, camera: camera)
            .preferredColorScheme(world.look)
    }
}

/// The tabs asked for while the account is still being read with none
/// kept on the phone (the first launch of this version, or a sign-in a
/// moment ago): the one place where nothing else can be shown yet. Never
/// on the way to the camera. A call gives up after twenty seconds, so
/// this never stays for ever; the camera is a tap away.
struct StartingView: View {
    let camera: () -> Void

    var body: some View {
        NavigationStack {
            ProgressView("Loading…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        HomeCameraButton(action: camera)
                    }
                }
        }
    }
}

/// Signed in, and the account could not be read: says why, and offers the
/// three things that can help, and the camera, which needs none of it.
struct FailedView: View {
    let world: World
    @ObservedObject var session: Session
    let why: String
    let camera: () -> Void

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
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HomeCameraButton(action: camera)
                }
            }
        }
    }
}

/// The three tabs of the design (docs/ui-v4-spec.md, §3): Feed, Scan and
/// Social. The bar is the system's own, so its glass is iOS's and follows
/// the phone's settings (transparency, contrast, text size), and it
/// shrinks to one circle as a screen scrolls down. Scan is an action, not
/// a place: it brings back the camera, the app's home (Home.swift), and
/// the tab that was open stays selected for when the tabs come back. The
/// cats' gallery is pushed from Feed; Profile and a person's page from
/// Social.
enum AppTab: String, CaseIterable {
    case feed, scan, social
}

/// One opening of Scan's cover over the tabs, and the mode it opens in: a
/// case's photos ("Report emergency"), or a new post from Feed's "+"
/// (photos chosen first). The plain camera is the home, not a cover.
struct ScanOpening: Identifiable {
    let id = UUID()
    let asCase: Bool
    var compose = false
}

/// The rest of the app, a tap from the camera (Home.swift): made behind
/// the camera once it is live, so the first page of the feed is read
/// before anyone asks, and kept while the camera is up, so coming back
/// finds every tab as it was left.
struct TabsView: View {
    let world: World
    @ObservedObject var session: Session
    let me: Me
    /// Scan, the tab: back to the camera, the app's home.
    let camera: () -> Void
    @State private var tab: AppTab = .feed
    /// Scan, open over the tabs: in its case mode when "Report emergency"
    /// opened it, or a new post from "+". One value, read by the cover as
    /// it opens: a second `@State` read inside an `isPresented:` cover was
    /// the value before the tap, and Scan opened outside its case mode
    /// (the walk, 2026-12-02).
    @State private var scanning: ScanOpening?

    var body: some View {
        // Scan never becomes the selected tab (docs/ui-v4-spec.md, §3): it
        // brings the camera back, the app's home, and the tab that was
        // open is the one the tabs come back to.
        TabView(selection: Binding(get: { tab }, set: { chosen in
            if chosen == .scan {
                camera()
            } else {
                tab = chosen
            }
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
                // Never shown: the tab is the camera's way back.
                Color.clear
            }
            Tab("Social", systemImage: "person.2.fill", value: AppTab.social) {
                SocialView(world: world, session: session, me: me)
            }
        }
        .tint(.orange)
        .tabBarFollowsScroll()
        .fullScreenCover(item: $scanning) { opening in
            // The terms are asked over the camera too: the home's dialog
            // (Home.swift) cannot show while the cover is up.
            ScanView(world: world, session: session, asCase: opening.asCase, compose: opening.compose)
                .termsDialog(session)
        }
        .onChange(of: tab) { _, opened in
            world.trail.mark("tab: \(opened.rawValue)")
        }
        // The upload queue opens and the terms are asked at the home, over
        // the camera, the tabs and the collection alike (Home.swift).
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
