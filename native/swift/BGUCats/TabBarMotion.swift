import SwiftUI

/// The tab bar's motion (docs/ui-v4-spec.md, §3): it shrinks to one
/// circle as a page scrolls down, and grows again as soon as the page
/// scrolls up, wherever it is, as Reddit's does. The system's
/// `.onScrollDown` alone grew it back only at the very top (the owner, on
/// TestFlight, 2026-12-02), so the pages tell the tabs which way they go
/// (`scrollMovesTabBar`), and the tabs hold the bar open (`.never`) after
/// more than 24 pt up, giving it back to the system's `.onScrollDown`
/// after more than 24 pt down or at the top: the design's thresholds for
/// Feed's own row (§4, `BarFold`). A class, so following the pages draws
/// nothing: only a change of `heldOpen` does.
final class TabBarMotion: ObservableObject {
    /// The bar is held open: a page scrolled up.
    @Published private(set) var heldOpen = false
    /// The way the page went last, and how far since it turned.
    private var down = true
    private var travel: CGFloat = 0

    /// Points past the last change of direction that move the bar.
    static let threshold: CGFloat = 24
    /// At or under this, a page is at its top: the system shows the whole
    /// bar there by itself.
    static let top: CGFloat = 8

    /// A page moved from `old` to `new`, each its distance from its top,
    /// held between its top and its bottom (a bounce is not a scroll).
    func scrolled(from old: CGFloat, to new: CGFloat) {
        let moved = new - old
        guard moved != 0 else { return }
        if new <= TabBarMotion.top {
            down = true
            travel = 0
            hold(false)
            return
        }
        let goingDown = moved > 0
        if goingDown != down {
            down = goingDown
            travel = 0
        }
        travel += abs(moved)
        if travel > TabBarMotion.threshold {
            hold(!down)
        }
    }

    /// A page that told the bar its way is gone (pushed under another,
    /// or its tab left): the next page starts with the system's rule.
    func reset() {
        down = true
        travel = 0
        hold(false)
    }

    private func hold(_ open: Bool) {
        if heldOpen != open {
            heldOpen = open
        }
    }
}

private struct TabBarMotionKey: EnvironmentKey {
    static var defaultValue: TabBarMotion? { nil }
}

extension EnvironmentValues {
    /// The tabs' bar, for the pages under it to say which way they scroll.
    /// Nil outside the tabs (Scan's cover, the start).
    var tabBarMotion: TabBarMotion? {
        get { self[TabBarMotionKey.self] }
        set { self[TabBarMotionKey.self] = newValue }
    }
}

/// On the tabs: the bar's behaviour follows the pages' scrolling.
private struct TabBarFollowsScroll: ViewModifier {
    @StateObject private var motion = TabBarMotion()

    func body(content: Content) -> some View {
        content
            .tabBarMinimizeBehavior(motion.heldOpen ? TabBarMinimizeBehavior.never : TabBarMinimizeBehavior.onScrollDown)
            .environment(\.tabBarMotion, motion)
    }
}

/// On a page's scroll view: tells the tabs' bar how far down the page is.
private struct ScrollMovesTabBar: ViewModifier {
    @Environment(\.tabBarMotion) private var motion

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                // How far below its top the page is, held between its top
                // and its bottom: pulling to refresh, or a bounce at the
                // end of the page, moves nothing.
                let top = -geometry.contentInsets.top
                let bottom = max(geometry.contentSize.height + geometry.contentInsets.bottom - geometry.containerSize.height, top)
                return min(max(geometry.contentOffset.y, top), bottom) - top
            } action: { old, new in
                motion?.scrolled(from: old, to: new)
            }
            .onDisappear {
                motion?.reset()
            }
    }
}

extension View {
    /// On the tabs (`TabsView`): the bar shrinks as a page scrolls down and
    /// grows as soon as it scrolls up.
    func tabBarFollowsScroll() -> some View {
        modifier(TabBarFollowsScroll())
    }

    /// On a page's scroll view under the tabs: it moves the tab bar.
    func scrollMovesTabBar() -> some View {
        modifier(ScrollMovesTabBar())
    }
}
