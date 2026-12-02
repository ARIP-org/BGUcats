import UIKit
import XCTest

/// Opens every screen in a simulator and keeps a picture of each, in light
/// and in dark: the same job tests/web does for the web app. Swift cannot be
/// compiled on Linux, so this run on a Mac is how anyone, an agent or a
/// person, sees a screen before it is merged.
///
/// The app is started with `-uiTesting`: it reads nothing from the network
/// and keeps nothing on the phone, its member and its posts are made up,
/// and its clock stands still, so two pictures of one screen are the same
/// picture. `-signedOut` starts it with nobody signed in; `-termsRequired`
/// with the terms not accepted, `-termsChanged` with terms that changed
/// after the account was read. `-look` names the look
/// to draw, and every picture is checked to be that look: on this job's
/// first run all ten came out light and nothing noticed.
final class ScreensUITests: XCTestCase {
    /// How long the walk waits for something it expects. It is the time
    /// after which the answer is "never", not "slowly": a wait that is met
    /// costs nothing, and the first walk runs on a simulator still busy
    /// starting up. There one question to it ("is the deleted post still
    /// there?") took nine seconds, a wait of ten gave up, and the next
    /// look showed the post gone (2026-11-24). The one short wait left is
    /// for something that must not come.
    private let patience: TimeInterval = 30
    /// How long the stand-in's queue waits before it tries a failed
    /// upload again (`waits: [20]` in BGUCatsApp.swift's stand-in). A wait
    /// for what only the retry brings is this plus the patience.
    private let retry: TimeInterval = 20

    override func setUp() {
        continueAfterFailure = false
    }

    // A walk is a test of its own for each look, and it is cut by launch
    // of the app: a launch starts from nothing, so a part needs nothing
    // that an earlier one did. The walk was one test a look until it grew
    // past its time limit with every step passing (#150, 2026-11-27: eight
    // minutes on a slow Mac, the light one 462 seconds). A test that nears
    // half its limit on the Mac is split the same way.

    func testAccountInLight() {
        account(look: "light")
    }

    func testAccountInDark() {
        account(look: "dark")
    }

    func testEveryScreenInLight() {
        walk(look: "light")
    }

    func testEveryScreenInDark() {
        walk(look: "dark")
    }

    /// The account's own launches: nobody signed in, a sign-in that ends,
    /// and the terms, asked before a like, again when they changed, and
    /// before a name suggested on a cat's page. Each is a launch of its
    /// own, closed before the next.
    private func account(look: String) {
        // Nobody signed in: the sign-in screen, with its one button. The
        // sheet behind it is Google's and is not opened here.
        let signedOut = XCUIApplication()
        signedOut.launchArguments = ["-uiTesting", "-look", look, "-signedOut"]
        signedOut.launch()
        let google = signedOut.descendants(matching: .any)["sign-in.google"].firstMatch
        XCTAssertTrue(google.waitForExistence(timeout: patience), "With nobody signed in, the app did not show the sign-in screen.")
        XCTAssertTrue(signedOut.buttons["App info"].exists, "The sign-in screen has no way to App info.")
        keep(signedOut, "sign-in-\(look)")
        signedOut.terminate()

        // A sign-in that ends while the app is open (the server refuses
        // the token): the sign-in screen comes up and says why, instead of
        // a feed whose every tap fails.
        let ending = XCUIApplication()
        ending.launchArguments = ["-uiTesting", "-look", look, "-signInEnds"]
        ending.launch()
        let heart = ending.descendants(matching: .any)["like.p1"].firstMatch
        XCTAssertTrue(heart.waitForExistence(timeout: patience), "The feed did not show its first post. \(onScreen(ending))")
        heart.tap()
        let again = ending.descendants(matching: .any)["sign-in.google"].firstMatch
        XCTAssertTrue(again.waitForExistence(timeout: patience), "The sign-in ended and the sign-in screen did not come up. \(onScreen(ending))")
        XCTAssertTrue(ending.staticTexts["Your sign-in ended. Sign in again."].exists, "The sign-in screen does not say why it is there. \(onScreen(ending))")
        keep(ending, "sign-in-ended-\(look)")
        ending.terminate()

        // The terms not accepted yet: the first like asks for them, in the
        // system's dialog over the feed, before anything is sent.
        let asking = XCUIApplication()
        asking.launchArguments = ["-uiTesting", "-look", look, "-termsRequired"]
        asking.launch()
        let mitzi = asking.descendants(matching: .any)["like.p1"].firstMatch
        XCTAssertTrue(mitzi.waitForExistence(timeout: patience), "The feed did not show its first post. \(onScreen(asking))")
        XCTAssertEqual(mitzi.label, "Like, 3")
        mitzi.tap()
        let terms = asking.alerts["Before you post"]
        XCTAssertTrue(terms.waitForExistence(timeout: patience), "A like before the terms did not ask for them. \(onScreen(asking))")
        XCTAssertTrue(terms.buttons["Accept and go on"].exists, "The terms' dialog has no way to accept. \(onScreen(asking))")
        keep(asking, "terms-\(look)")

        // "Cancel": nothing is sent, and the like is not counted. The
        // first match: iOS 26 reports a dialog's button twice, a button
        // inside a button with the same name, and a tap that wants exactly
        // one refuses both (2026-11-24, the first time this ran on a Mac).
        answer(terms, "Cancel")
        XCTAssertTrue(gone(terms), "The terms' dialog stayed after Cancel.")
        XCTAssertEqual(mitzi.value as? String, "not liked", "A declined like was counted.")
        XCTAssertEqual(mitzi.label, "Like, 3", "A declined like changed the count.")

        // Asked again at the next like; accepting lets the like through.
        mitzi.tap()
        XCTAssertTrue(terms.waitForExistence(timeout: patience), "The next like did not ask for the terms again. \(onScreen(asking))")
        answer(terms, "Accept and go on")
        let counted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Like, 4"), object: mitzi)
        XCTAssertEqual(XCTWaiter().wait(for: [counted], timeout: patience), .completed, "After accepting the terms the like was not counted. \(onScreen(asking))")
        XCTAssertEqual(mitzi.value as? String, "liked")

        // Accepted once: taking the like back and liking again asks nothing.
        mitzi.tap()
        let undone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Like, 3"), object: mitzi)
        XCTAssertEqual(XCTWaiter().wait(for: [undone], timeout: patience), .completed, "Taking the like back did not count. \(onScreen(asking))")
        mitzi.tap()
        XCTAssertFalse(asking.alerts.firstMatch.waitForExistence(timeout: 2), "A like after the terms were accepted asked again. \(onScreen(asking))")
        let recounted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Like, 4"), object: mitzi)
        XCTAssertEqual(XCTWaiter().wait(for: [recounted], timeout: patience), .completed, "The second like was not counted. \(onScreen(asking))")

        // The trail says what was asked and answered, never who.
        let lines = appInfo(asking)
        for line in ["terms: asked", "terms: declined", "terms: accepted"] {
            XCTAssertTrue(lines.contains(line), "App info did not keep \"\(line)\".")
        }
        asking.terminate()

        // The terms changed after the account was read: the server refuses
        // the like, and the app asks once more instead of showing its word.
        let changed = XCUIApplication()
        changed.launchArguments = ["-uiTesting", "-look", look, "-termsChanged"]
        changed.launch()
        let late = changed.descendants(matching: .any)["like.p1"].firstMatch
        XCTAssertTrue(late.waitForExistence(timeout: patience), "The feed did not show its first post. \(onScreen(changed))")
        late.tap()
        let asked = changed.alerts["Before you post"]
        XCTAssertTrue(asked.waitForExistence(timeout: patience), "A like refused for the terms did not ask for them. \(onScreen(changed))")
        answer(asked, "Accept and go on")
        let through = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Like, 4"), object: late)
        XCTAssertEqual(XCTWaiter().wait(for: [through], timeout: patience), .completed, "After accepting the changed terms the like was not counted. \(onScreen(changed))")
        XCTAssertFalse(changed.alerts["That did not work"].exists, "The server's refusal was shown. \(onScreen(changed))")
        changed.terminate()

        // The terms not accepted yet, on a cat's page: a name suggested asks
        // for them first. "Cancel" sends nothing; accepting sends the name
        // as it was typed, and the poll the server answers shows it as the
        // member's, "Being checked".
        let naming = XCUIApplication()
        naming.launchArguments = ["-uiTesting", "-look", look, "-termsRequired"]
        naming.launch()
        openCats(naming)
        let namingCat = find(naming, "gallery.c1")
        XCTAssertTrue(namingCat.waitForExistence(timeout: patience), "The gallery did not show its cats. \(onScreen(naming))")
        namingCat.tap()
        // "Suggest a name" is a large glass button (the v4 design, §7):
        // the name is typed in the system's alert, and kept there when the
        // terms are declined, so the next try sends it as it was.
        let suggestName = naming.buttons["poll.suggest"].firstMatch
        XCTAssertTrue(suggestName.waitForExistence(timeout: patience), "Mitzi's page has no \"Suggest a name\". \(onScreen(naming))")
        reveal(suggestName, in: naming)
        XCTAssertEqual(suggestName.label, "Suggest a name")
        suggestName.tap()
        let typing = naming.alerts["Suggest a name"]
        XCTAssertTrue(typing.waitForExistence(timeout: patience), "\"Suggest a name\" did not ask for the name. \(onScreen(naming))")
        let nameField = typing.textFields.firstMatch
        XCTAssertTrue(nameField.waitForExistence(timeout: patience), "The alert has no field for the name. \(onScreen(naming))")
        nameField.tap()
        nameField.typeText("Hummus")
        answer(typing, "Suggest")
        let askFirst = naming.alerts["Before you post"]
        XCTAssertTrue(askFirst.waitForExistence(timeout: patience), "A name suggested before the terms did not ask for them. \(onScreen(naming))")
        answer(askFirst, "Cancel")
        XCTAssertTrue(gone(askFirst), "The terms' dialog stayed after Cancel.")
        XCTAssertFalse(find(naming, "poll.option.hummus").exists, "A suggestion declined at the terms reached the poll. \(onScreen(naming))")
        suggestName.tap()
        XCTAssertTrue(typing.waitForExistence(timeout: patience), "\"Suggest a name\" did not ask again. \(onScreen(naming))")
        XCTAssertEqual(typing.textFields.firstMatch.value as? String, "Hummus", "The name declined at the terms was not kept.")
        answer(typing, "Suggest")
        XCTAssertTrue(askFirst.waitForExistence(timeout: patience), "The next suggestion did not ask for the terms again. \(onScreen(naming))")
        answer(askFirst, "Accept and go on")
        let hummus = find(naming, "poll.option.hummus")
        XCTAssertTrue(hummus.waitForExistence(timeout: patience), "The name suggested is not in the poll. \(onScreen(naming))")
        XCTAssertEqual(hummus.label, "Hummus, 1 vote, Being checked", "The name suggested is not the member's, being checked.")
        XCTAssertEqual(hummus.value as? String, "chosen", "The name suggested does not carry the member's vote.")
        XCTAssertTrue(find(naming, "poll.suggested").exists, "The poll does not say the name is in. \(onScreen(naming))")
        keep(naming, "cat-poll-suggested-\(look)")
        let namingInfo = appInfo(naming)
        XCTAssertEqual(served(namingInfo).filter { $0.hasPrefix("suggest") }, ["suggest Hummus, new"], "Not one suggestion, as typed: \(served(namingInfo))")
        let namingTrail = namingInfo.components(separatedBy: "stand-in server:").first ?? namingInfo
        for line in ["terms: asked", "terms: declined", "terms: accepted", "poll: suggested, being checked"] {
            XCTAssertTrue(namingTrail.contains(line), "App info did not keep \"\(line)\".")
        }
        XCTAssertFalse(namingTrail.contains("Hummus") || namingTrail.contains("hummus"), "The trail holds the name suggested.")
        // The rest of the profile, in the same launch: its feed still has
        // the member's post being checked, and the terms were accepted
        // above. It ends with the account deleted.
        profile(naming, look: look)
        naming.terminate()
        // Profile again, with no drawn photos: the simulator has no
        // camera, so the photo's menu offers none.
        profileWithNoCamera(look: look)
    }

    /// A launch of its own, short, after the account's: no drawn photos,
    /// so the app sees the simulator as it is, with no camera. The photo's
    /// menu has "Choose from library" and no "Take photo".
    private func profileWithNoCamera(look: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-look", look, "-noDrawn"]
        app.launch()
        openProfile(app)
        let photo = app.buttons["profile.photo"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: patience), "Profile has no photo button. \(onScreen(app))")
        openMenu(photo, in: app, until: "Choose from library")
        XCTAssertFalse(item(app, "Take photo").exists, "With no camera, the menu offers to take a photo. \(onScreen(app))")
        app.terminate()
    }

    /// Signed in, with the terms accepted: Home and a post's menus, Profile
    /// and App info, then Cats. One launch, in this order. Achievements
    /// are a launch of their own, in the invite's test (#180: on a slow
    /// Mac this walk alone ran 9 min 50 s of its ten).
    private func walk(look: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-look", look]
        app.launch()

        // Signed in, it opens on Home: the feed, under its row of glass.
        XCTAssertTrue(atFeed(app), "The app did not open on Home. \(onScreen(app))")
        let first = app.descendants(matching: .any)["like.p1"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: patience), "The feed did not show its first post. \(onScreen(app))")
        XCTAssertTrue(app.staticTexts["By the library steps again, asleep in the sun."].exists, "The first post's words are not on screen. \(onScreen(app))")
        // The v4 card (#230): "First Tester met Mitzi", the cat a button
        // to its page, and the time alone. Never a place, though the
        // server sent the first post's (`library`): docs/ui-v4-spec.md, §1.
        let met = find(app, "post.when.p1")
        XCTAssertTrue(met.label.hasSuffix(" ago"), "The first post's line is not its time alone. \(met.label)")
        XCTAssertFalse(met.label.contains("@") || met.label.contains("Aranne"), "The first post's line says more than when. \(met.label)")
        XCTAssertEqual(find(app, "post.cat.p1").label, "Open Mitzi", "The first post's cat is not a way to its page. \(onScreen(app))")
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Aranne Library")).firstMatch.exists, "A place's name is on Home. \(onScreen(app))")
        // The author first, while the feed is at its top: scrolled back
        // up to it, the first post's author stops under the navigation
        // bar, and a tap there lands on the bar (the light walk,
        // 2026-11-29).
        feedAuthor(app, look: look)

        // A like counts at once and stays.
        reveal(first, in: app)
        XCTAssertEqual(first.value as? String, "not liked")
        first.tap()
        let liked = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "liked"), object: first)
        XCTAssertEqual(XCTWaiter().wait(for: [liked], timeout: patience), .completed, "Tapping the heart did not like the post.")
        keep(app, "home-liked-\(look)")

        // The vote card, below the first post: reached by scrolling down,
        // so what is tapped comes up from below, never from under the bar.
        feedVotes(app, look: look)

        // A post's menu. On the member's own post (the second): Delete,
        // with the system's confirmation; the card leaves the feed.
        let own = app.descendants(matching: .any)["menu.p2"].firstMatch
        reveal(own, in: app)
        own.tap()
        let delete = app.buttons["Delete post"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: patience), "The menu on one's own post has no Delete. \(onScreen(app))")
        XCTAssertFalse(app.buttons["Report"].exists, "The menu on one's own post offers Report. \(onScreen(app))")
        keep(app, "post-menu-own-\(look)")
        delete.tap()
        let confirming = app.alerts.firstMatch
        XCTAssertTrue(confirming.buttons["Delete"].firstMatch.waitForExistence(timeout: patience), "Delete did not ask first. \(onScreen(app))")
        answer(confirming, "Delete")
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: own)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: patience), .completed, "The deleted post is still in the feed. \(onScreen(app))")
        // Two cards are left: the first and the third.
        reveal(app.descendants(matching: .any)["menu.p1"].firstMatch, in: app)
        let other = app.descendants(matching: .any)["menu.p3"].firstMatch
        reveal(other, in: app)
        // The third's area is an id this app does not know: no place, and
        // never the id; its line is its time alone, as every post's.
        let unknown = find(app, "post.when.p3").label
        XCTAssertTrue(unknown.hasSuffix(" ago"), "The third post's line is not there. \(onScreen(app))")
        XCTAssertFalse(unknown.contains(", at ") || unknown.contains("old-quad"), "A post with an unknown area shows one. \(unknown)")
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "old-quad")).firstMatch.exists, "An area's raw id is on screen. \(onScreen(app))")
        XCTAssertFalse(app.descendants(matching: .any)["like.p2"].firstMatch.exists, "The deleted post came back. \(onScreen(app))")

        // On anyone else's: Report, a sheet with the six reasons, and thanks.
        other.tap()
        let report = app.buttons["Report"].firstMatch
        XCTAssertTrue(report.waitForExistence(timeout: patience), "The menu on another's post has no Report. \(onScreen(app))")
        XCTAssertFalse(app.buttons["Delete post"].exists, "The menu on another's post offers Delete. \(onScreen(app))")
        keep(app, "post-menu-other-\(look)")
        report.tap()
        for reason in ["spam", "offensive", "harassment", "privacy", "not_cat", "other"] {
            let row = app.descendants(matching: .any)["reason.\(reason)"].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: patience), "The report sheet has no reason \(reason). \(onScreen(app))")
        }
        // The button itself, asked for as a button. Asked for as "any
        // element", the first to answer was something around it in the
        // bar, which is always enabled: the walk said a report could be
        // sent with no reason, on a sheet whose button was greyed out
        // (#126 merged with that failing, 2026-11-24).
        let send = app.buttons["report.send"].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: patience), "The report sheet has no Send. \(onScreen(app))")
        keep(app, "report-\(look)")
        XCTAssertFalse(send.isEnabled, "A report can be sent with no reason. \(onScreen(app))")
        app.descendants(matching: .any)["reason.spam"].firstMatch.tap()
        XCTAssertTrue(send.isEnabled, "Choosing a reason did not let the report go.")
        send.tap()
        let thanks = app.descendants(matching: .any)["report.thanks"].firstMatch
        XCTAssertTrue(thanks.waitForExistence(timeout: patience), "Sending a report did not say thank you. \(onScreen(app))")
        app.descendants(matching: .any)["report.done"].firstMatch.tap()
        XCTAssertTrue(thanks.waitForNonExistence(timeout: patience), "Done did not close the report. \(onScreen(app))")

        // Scan a cat has its own walk below, and Cats comes last in this
        // one, after App info: a search leaves the keyboard over the tabs.
        // Social (docs/ui-v4-spec.md, §10): the pill says who is signed in,
        // the achievements card has the web card's numbers once read, the
        // podium is this month's, and My posts are a grid.
        socialRoot(app)
        let pill = app.buttons["social.profile"].firstMatch
        XCTAssertTrue(pill.label.hasPrefix("Test Member, "), "The pill does not say who is signed in: \(pill.label)")
        XCTAssertTrue(pill.label.hasSuffix(" cats met"), "The pill does not say how many cats were met: \(pill.label)")
        XCTAssertTrue(app.buttons["social.add-friends"].firstMatch.exists, "Social has no way to Add friends. \(onScreen(app))")
        let card = app.buttons["social.achievements"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: patience), "Social has no achievements card. \(onScreen(app))")
        let summed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@ OR label CONTAINS %@", "120 points · 2 badges", "120 points · 2 badges"),
            object: card
        )
        XCTAssertEqual(XCTWaiter().wait(for: [summed], timeout: patience), .completed, "The achievements card does not say \"120 points · 2 badges\". \(onScreen(app))")
        XCTAssertTrue(find(app, "podium.1").waitForExistence(timeout: patience), "Social has no podium. \(onScreen(app))")
        XCTAssertTrue(find(app, "social.friends").exists, "Social has no way to Friends. \(onScreen(app))")
        XCTAssertTrue(find(app, "social.my-posts").exists, "Social has no My posts. \(onScreen(app))")
        XCTAssertFalse(app.searchFields.firstMatch.exists, "Social has a search. \(onScreen(app))")
        keep(app, "social-\(look)")

        // Profile, from the pill, says who is signed in.
        openProfile(app)
        keep(app, "profile-\(look)")
        XCTAssertTrue(find(app, "profile.me").exists, "Profile does not say who is signed in.")
        XCTAssertTrue(signOutBelow(app), "Profile has no way to sign out.")

        // Profile, then "App info".
        let row = find(app, "row.app-info")
        reveal(row, in: app)
        row.tap()
        let text = app.descendants(matching: .any)["app-info.text"].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: patience), "App info did not open.")
        // Selectable text may be read out as a value, not a label.
        let shown = text.label + "\n" + (text.value as? String ?? "")
        XCTAssertTrue(shown.contains("kind: iPhone app (Swift)"), "App info does not say what kind of app this is.")
        XCTAssertTrue(shown.contains("start: ready"), "App info does not show what the app was doing.")
        XCTAssertTrue(shown.contains("tab: social"), "App info did not keep the tab that was opened.")
        XCTAssertTrue(shown.contains("feed: 3 posts"), "App info did not keep that the feed was read.")
        XCTAssertTrue(shown.contains("post: deleted"), "App info did not keep that a post was deleted.")
        XCTAssertTrue(shown.contains("report: sent (spam)"), "App info did not keep that a report was sent.")
        XCTAssertFalse(shown.contains("p2") || shown.contains("p3"), "App info names a post.")
        // The vote card's vote and the vote taken back, and the author
        // opened: what happened, never which cat, which name or whose page.
        // (The stand-in marks no "api:" lines: the live backend's own line,
        // "api: vote 200 in … ms", is held by tests/native.)
        let homeTrail = shown.components(separatedBy: "stand-in server:").first ?? shown
        for line in ["feed: 3 posts, 1 vote card", "poll: voted", "feed: voted", "poll: vote taken back", "feed: vote taken back", "feed: opened an author", "person: opened"] {
            XCTAssertTrue(homeTrail.contains(line), "App info did not keep \"\(line)\".")
        }
        for word in ["Laila", "laila", "Kafe", "Shachor", "First Tester", "Aranne Library", "old-quad"] {
            XCTAssertFalse(homeTrail.contains(word), "The trail holds \"\(word)\".")
        }
        keep(app, "app-info-\(look)")

        let copy = app.descendants(matching: .any)["app-info.copy"].firstMatch
        copy.tap()
        XCTAssertTrue(app.buttons["Copied"].waitForExistence(timeout: patience), "Copying did not say it copied.")

        cats(app, look: look)
        app.terminate()
    }

    /// Friends' votes on Shachor's name, the card between the first post
    /// and the second, in the server's order: who voted for what, the
    /// three names with their shares, and the foot. A tap on a name votes
    /// and the card is drawn from the answer; a tap on it again takes the
    /// vote back. The cat's cover opens its page. Home is kept with the
    /// card on screen, and again after the vote.
    private func feedVotes(_ app: XCUIApplication, look: String) {
        let laila = find(app, "vote.option.laila")
        reveal(laila, in: app)
        expect(app, "vote.words.c2", "First Tester, Second Tester and 1 other voted to call Shachor “Laila”")
        XCTAssertEqual(laila.label, "Laila, 38%")
        XCTAssertEqual(laila.value as? String, "not chosen", "A name is the member's before any vote.")
        XCTAssertEqual(find(app, "vote.option.shachor").label, "Shachor, 50%")
        XCTAssertEqual(find(app, "vote.option.kafe").label, "Kafe, 13%")
        XCTAssertEqual(find(app, "vote.foot.c2").label, "8 votes · 4 friends voted")
        XCTAssertTrue(find(app, "vote.all.c2").exists, "The vote card has no All names. \(onScreen(app))")
        // Between the posts: below the first, above the second.
        let second = find(app, "menu.p2")
        reveal(second, in: app)
        // The member's own post has no area: its line is the time alone.
        XCTAssertFalse(find(app, "post.when.p2").label.contains(", at "), "A post with no area shows one. \(find(app, "post.when.p2").label)")
        XCTAssertLessThan(find(app, "vote.foot.c2").frame.maxY, second.frame.minY, "The vote card is not above the second post. \(onScreen(app))")
        reveal(laila, in: app)
        keep(app, "home-\(look)")

        // A vote: the member's choice marked, the shares as the server
        // answered them, and the foot says "You and".
        laila.tap()
        expect(app, "vote.option.laila", "Laila, 44%")
        XCTAssertEqual(laila.value as? String, "chosen", "The vote is not shown as the member's choice.")
        XCTAssertEqual(find(app, "vote.option.shachor").label, "Shachor, 44%")
        XCTAssertEqual(find(app, "vote.option.kafe").label, "Kafe, 11%")
        expect(app, "vote.foot.c2", "9 votes · You and 4 friends voted")
        expect(app, "vote.words.c2", "First Tester, Second Tester and 1 other voted to call Shachor “Laila”")
        keep(app, "home-voted-\(look)")

        // Taken back by a tap on the choice: as it was.
        laila.tap()
        expect(app, "vote.option.laila", "Laila, 38%")
        XCTAssertEqual(laila.value as? String, "not chosen", "The vote taken back is still shown.")
        expect(app, "vote.foot.c2", "8 votes · 4 friends voted")

        // The cover opens the cat's page, on Home's stack; back to the feed.
        let cover = find(app, "vote.cat.c2")
        reveal(cover, in: app)
        cover.tap()
        let name = find(app, "cat.name")
        XCTAssertTrue(name.waitForExistence(timeout: patience), "The vote card's cat did not open its page. \(onScreen(app))")
        XCTAssertEqual(name.label, "Shachor")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(atFeed(app), "Back did not come to Home. \(onScreen(app))")
    }

    /// A post's author, photo and name, opens their page on Home's stack;
    /// there the same card's author is not a link to the page already
    /// open. Back to the feed.
    private func feedAuthor(_ app: XCUIApplication, look: String) {
        let author = find(app, "author.p1")
        reveal(author, in: app)
        XCTAssertEqual(author.label, "Open First Tester's page")
        author.tap()
        let name = find(app, "person.name")
        XCTAssertTrue(name.waitForExistence(timeout: patience), "A post's author did not open their page. \(onScreen(app))")
        XCTAssertEqual(name.label, "First Tester")
        XCTAssertTrue(find(app, "like.p1").waitForExistence(timeout: patience), "The author's page has no post. \(onScreen(app))")
        XCTAssertFalse(find(app, "author.p1").exists, "On the author's own page, the author is a link to it. \(onScreen(app))")
        keep(app, "person-from-feed-\(look)")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(atFeed(app), "Back did not come to Home. \(onScreen(app))")
    }

    /// Achievements, Social's card and its pop-up (docs/ui-v4-spec.md,
    /// §10, §11): the made-up member part-way through level 2, two badges
    /// earned and four locked, the badge and the rule this app does not
    /// know left out; a tap on a locked badge and on an earned one says how
    /// each is earned. Closed by its `xmark`, then opened again and closed
    /// by a swipe down on its top: Social as it was.
    private func achievements(_ app: XCUIApplication, look: String) {
        let card = app.buttons["social.achievements"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: patience), "Social has no achievements card. \(onScreen(app))")
        card.tap()
        let popup = find(app, "achievements.popup")
        XCTAssertTrue(popup.waitForExistence(timeout: patience), "The achievements card did not open its pop-up. \(onScreen(app))")
        let points = find(app, "achievements.points")
        XCTAssertTrue(points.waitForExistence(timeout: patience), "Achievements did not show the points. \(onScreen(app))")
        XCTAssertEqual(points.label, "120 social points")
        expect(app, "achievements.level", "Level 2 · Cat Spotter")
        expect(app, "achievements.next", "80 to Level 3")
        XCTAssertTrue(find(app, "achievements.progress").exists, "Achievements has no bar to the next level. \(onScreen(app))")
        // Encounters on the second tile: the stand-in sends no cats fed.
        XCTAssertEqual(find(app, "achievements.tile.catsMet").label, "7 Cats met")
        XCTAssertEqual(find(app, "achievements.tile.encounters").label, "12 Encounters")
        XCTAssertFalse(find(app, "achievements.tile.catsFed").exists, "A cats-fed tile with no cats fed sent. \(onScreen(app))")
        XCTAssertEqual(find(app, "achievements.tile.posts").label, "24 Posts")
        expect(app, "achievements.badges-of", "2 of 6")
        let earned = app.buttons["badge.first-meow"].firstMatch
        XCTAssertTrue(earned.waitForExistence(timeout: patience), "Achievements has no First Meow. \(onScreen(app))")
        XCTAssertEqual(earned.value as? String, "earned")
        let locked = app.buttons["badge.explorer"].firstMatch
        XCTAssertEqual(locked.value as? String, "locked")
        XCTAssertFalse(find(app, "badge.critic").exists, "A badge this app does not know is shown. \(onScreen(app))")
        XCTAssertFalse(find(app, "badge.snack-giver").exists, "A badge the server did not send is shown. \(onScreen(app))")
        keep(app, "achievements-\(look)")

        // A tap on a locked badge, then on an earned one: how each is
        // earned, in the web app's words, under the badges.
        locked.tap()
        let how = find(app, "achievements.how")
        reveal(how, in: app)
        expect(app, "achievements.how", "Not yet. Meet cats in every part of campus.")
        keep(app, "achievements-badge-\(look)")
        reveal(earned, in: app)
        earned.tap()
        expect(app, "achievements.how", "Earned. Save your first encounter with a cat.")

        // Earn: the one rule it knows, its name and its points, not the other.
        let rule = find(app, "rule.post")
        reveal(rule, in: app)
        XCTAssertTrue(rule.label.contains("Meet & post a cat") && rule.label.contains("+5"), "The rule is not in the web app's words: \(rule.label)")
        XCTAssertFalse(find(app, "rule.grade").exists, "A rule this app does not know is shown. \(onScreen(app))")

        // Closed by its xmark.
        let close = app.buttons["achievements.close"].firstMatch
        reveal(close, in: app)
        close.tap()
        XCTAssertTrue(gone(popup), "The pop-up stayed after its xmark. \(onScreen(app))")
        XCTAssertTrue(card.isHittable, "Social is not as it was under the pop-up. \(onScreen(app))")

        // Again, and closed by a swipe down on its top.
        card.tap()
        XCTAssertTrue(close.waitForExistence(timeout: patience), "The achievements card did not open its pop-up again. \(onScreen(app))")
        let grip = close.coordinate(withNormalizedOffset: CGVector(dx: -3, dy: 0.5))
        grip.press(forDuration: 0.1, thenDragTo: grip.withOffset(CGVector(dx: 0, dy: 260)))
        XCTAssertTrue(gone(popup), "A swipe down did not close the pop-up. \(onScreen(app))")
    }

    /// Achievements, a launch of its own (out of the every-screen walk,
    /// #180): the pop-up from Social's card, and what App info kept of it.
    private func achievementsLaunch(look: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-look", look]
        app.launch()
        socialRoot(app)
        achievements(app, look: look)
        let shown = appInfo(app)
        XCTAssertTrue(shown.contains("achievements: opened"), "App info did not keep that Achievements opened.")
        XCTAssertTrue(shown.contains("achievements: shown"), "App info did not keep that Achievements were read.")
        app.terminate()
    }

    /// A launch of its own, where `GET /achievements` always fails: the
    /// card has no numbers and still opens the pop-up, which says it could
    /// not load them, with Try again; Try again reads once more.
    private func achievementsFailed(look: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-look", look, "-achievementsFail"]
        app.launch()
        socialRoot(app)
        let card = app.buttons["social.achievements"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: patience), "Social has no achievements card. \(onScreen(app))")
        card.tap()
        let retry = app.buttons["achievements.retry"].firstMatch
        XCTAssertTrue(retry.waitForExistence(timeout: patience), "Achievements that failed offer no Try again. \(onScreen(app))")
        XCTAssertTrue(app.staticTexts["Your achievements could not be loaded."].exists, "The failure is not in the web app's words. \(onScreen(app))")
        XCTAssertFalse(find(app, "achievements.points").exists, "Achievements that failed show points. \(onScreen(app))")
        keep(app, "achievements-failed-\(look)")
        retry.tap()
        XCTAssertTrue(retry.waitForExistence(timeout: patience), "Try again did not come back after a second failure. \(onScreen(app))")
        app.buttons["achievements.close"].firstMatch.tap()
        XCTAssertTrue(gone(retry), "The pop-up stayed after its xmark. \(onScreen(app))")

        // The card's call, the pop-up's and Try again's: three at least.
        let shown = appInfo(app)
        let asked = served(shown).filter { $0.hasPrefix("achievements") }
        XCTAssertGreaterThanOrEqual(asked.count, 3, "Try again did not read again: \(asked)")
        XCTAssertEqual(Set(asked), ["achievements 503"], "Not only failed calls: \(asked)")
        let trail = shown.components(separatedBy: "stand-in server:").first ?? shown
        for line in ["achievements: opened", "achievements: not loaded (503)"] {
            XCTAssertTrue(trail.contains(line), "App info did not keep \"\(line)\".")
        }
        app.terminate()
    }

    /// Cats (the v4 design, §6 and §7): the gallery, two columns of the
    /// made-up campus's three cats, their names alone, under the cat of
    /// the day (Shachor, back since 2026-12-02);
    /// its sort menu, the design's four with "Most met" checked, and
    /// "Name" chosen; Mitzi's page: the cover, her name, her likes and
    /// GPA pills, About with Posts and Last seen, the feeding card, the
    /// map circle; her name poll voted on, moved and taken back, with no
    /// share shown before the vote; Met by, and "See all" with her post
    /// liked there; back to the gallery as it was; the page of the cat
    /// with no name, where nothing is put in place of what the server
    /// did not send; and the search, with one cat left and with none.
    /// The like on Home earlier in the walk reached the made-up server,
    /// so her post starts liked.
    private func cats(_ app: XCUIApplication, look: String) {
        openCats(app)
        let mitzi = find(app, "gallery.c1")
        XCTAssertTrue(mitzi.waitForExistence(timeout: patience), "The gallery did not show its cats. \(onScreen(app))")
        XCTAssertFalse(app.staticTexts["Not built yet"].exists, "Cats still says it is not built.")
        XCTAssertTrue(find(app, "gallery.c2").exists, "The gallery has no Shachor. \(onScreen(app))")
        XCTAssertTrue(find(app, "gallery.c3").exists, "The gallery has no cat with no name. \(onScreen(app))")
        // The cat of the day, above the masonry (the owner, 2026-12-02).
        let today = find(app, "cats.today")
        XCTAssertTrue(today.exists, "The gallery has no cat of the day. \(onScreen(app))")
        XCTAssertTrue(app.staticTexts["Cat of the day"].exists, "The cat of the day has no heading. \(onScreen(app))")
        XCTAssertLessThan(today.frame.minY, mitzi.frame.minY, "The cat of the day is not above the masonry. \(onScreen(app))")
        XCTAssertFalse(find(app, "cats.map").exists, "The gallery still has the map's button: it is on a cat's page. \(onScreen(app))")
        // The name alone: no place under a tile (§1).
        XCTAssertFalse(app.staticTexts["Aranne Library"].exists, "A tile names a place. \(onScreen(app))")
        // Two columns: Mitzi and Shachor side by side, the third under one.
        let shachor = find(app, "gallery.c2")
        let third = find(app, "gallery.c3")
        XCTAssertLessThan(mitzi.frame.minX, shachor.frame.minX, "The gallery is not two columns. \(onScreen(app))")
        XCTAssertGreaterThan(third.frame.minY, mitzi.frame.minY, "The third cat is not under the first two. \(onScreen(app))")
        keep(app, "cats-\(look)")

        // The sort: the system's menu on the bar's circle, the design's four
        // (Highest GPA because the made-up cats have grades), "Most met"
        // checked; "Name" chosen keeps the made-up campus's order.
        let sort = app.buttons["cats.sort"].firstMatch
        XCTAssertTrue(sort.waitForExistence(timeout: patience), "The gallery has no way to sort. \(onScreen(app))")
        sort.tap()
        let byName = app.buttons["Name"].firstMatch
        XCTAssertTrue(byName.waitForExistence(timeout: patience), "The sort menu did not open. \(onScreen(app))")
        for option in ["Most met", "Recently seen", "Highest GPA"] {
            XCTAssertTrue(app.buttons[option].firstMatch.exists, "The sort menu has no \"\(option)\". \(onScreen(app))")
        }
        XCTAssertTrue(app.buttons["Most met"].firstMatch.isSelected, "\"Most met\" is not the sort at first. \(onScreen(app))")
        keep(app, "cats-sort-\(look)")
        byName.tap()
        XCTAssertTrue(gone(byName), "The sort menu stayed open. \(onScreen(app))")
        XCTAssertTrue(mitzi.waitForExistence(timeout: patience) && find(app, "gallery.c3").exists, "Sorting by name lost a cat. \(onScreen(app))")
        XCTAssertLessThan(mitzi.frame.minX, shachor.frame.minX, "By name, Mitzi is not first. \(onScreen(app))")
        sort.tap()
        let mostMet = app.buttons["Most met"].firstMatch
        XCTAssertTrue(mostMet.waitForExistence(timeout: patience), "The sort menu did not open again. \(onScreen(app))")
        XCTAssertTrue(app.buttons["Name"].firstMatch.isSelected, "The sort chosen is not checked. \(onScreen(app))")
        mostMet.tap()
        XCTAssertTrue(gone(mostMet), "The sort menu stayed open. \(onScreen(app))")

        // Mitzi's page: the cover, the name, the two pills, About, the
        // feeding card and the map circle.
        reveal(mitzi, in: app)
        mitzi.tap()
        let name = find(app, "cat.name")
        XCTAssertTrue(name.waitForExistence(timeout: patience), "A cat's page did not open. \(onScreen(app))")
        XCTAssertEqual(name.label, "Mitzi")
        for part in ["cat.hero", "cat.likes", "cat.gpa", "cat.about", "cat.bio", "cat.number.posts", "cat.number.last-seen"] {
            XCTAssertTrue(find(app, part).waitForExistence(timeout: patience), "Mitzi's page has no \(part). \(onScreen(app))")
        }
        expect(app, "cat.likes", "3 likes")
        expect(app, "cat.gpa", "GPA 4.0")
        expect(app, "cat.number.posts", "Post, 1")
        // §1: no place name, and no counter of meetings for its own sake.
        for left in ["cat.area", "cat.coat", "cat.met", "cat.number.likes", "cat.number.first-seen"] {
            XCTAssertFalse(find(app, left).exists, "Mitzi's page still shows \(left). \(onScreen(app))")
        }
        XCTAssertFalse(app.staticTexts["Usually near Aranne Library"].exists, "A cat's page names a place. \(onScreen(app))")
        // The map circle in the bar; the map is the map walk's.
        let toMap = app.buttons["cat.map"].firstMatch
        XCTAssertTrue(toMap.exists, "Mitzi's page has no \"Show on map\". \(onScreen(app))")
        XCTAssertEqual(toMap.label, "Show on map")
        keep(app, "cat-\(look)")
        // When she was last fed, and "I fed this cat": the `feeding` flag
        // is on. Scrolled to, so the card is in the picture. The sheet is
        // the feeding walk's (#177).
        let feedButton = find(app, "cat.fed.log")
        XCTAssertTrue(feedButton.waitForExistence(timeout: patience), "Mitzi's page has no feeding card. \(onScreen(app))")
        reveal(feedButton, in: app)
        let lastFed = find(app, "cat.fed.last").label
        XCTAssertTrue(lastFed.hasPrefix("Last fed ") && lastFed != "Last fed just now", "The card does not say when she was last fed. \(lastFed)")
        XCTAssertTrue(find(app, "cat.fed.by").exists, "The card does not say who logs feedings. \(onScreen(app))")
        keep(app, "cat-about-\(look)")

        // The name poll: her name leading, a second name, and the member's
        // own suggestion still being checked, with no vote of theirs on it.
        // Revealed from its top, so the whole poll is in the picture.
        reveal(find(app, "poll.total"), in: app)
        let leader = find(app, "poll.option.mitzi")
        let runnerUp = find(app, "poll.option.pilpel")
        let pending = find(app, "poll.option.ptitim")
        XCTAssertTrue(leader.waitForExistence(timeout: patience), "Mitzi's page has no name poll. \(onScreen(app))")
        XCTAssertEqual(leader.label, "Mitzi, 5 votes, LEADING", "The leader is not marked.")
        XCTAssertEqual(runnerUp.label, "Pilpel, 2 votes")
        XCTAssertEqual(pending.label, "Ptitim, 0 votes, Being checked", "The member's own name is not marked as being checked.")
        XCTAssertEqual(find(app, "poll.total").label, "7 votes")
        for option in [leader, runnerUp, pending] {
            XCTAssertEqual(option.value as? String, "not chosen", "\(option.identifier) is chosen before any vote.")
        }
        XCTAssertTrue(app.buttons["poll.suggest"].firstMatch.exists, "The poll has no \"Suggest a name\". \(onScreen(app))")
        keep(app, "cat-poll-\(look)")

        // A vote: the member's choice, and the counts as the server answered.
        runnerUp.tap()
        expect(app, "poll.option.pilpel", "Pilpel, 3 votes")
        XCTAssertEqual(runnerUp.value as? String, "chosen", "The vote is not shown as the member's choice.")
        expect(app, "poll.total", "8 votes")
        keep(app, "cat-poll-voted-\(look)")
        // Moved to another option, then taken back by a tap on the choice.
        leader.tap()
        expect(app, "poll.option.mitzi", "Mitzi, 6 votes, LEADING")
        XCTAssertEqual(runnerUp.label, "Pilpel, 2 votes", "The vote moved and stayed counted where it was.")
        XCTAssertEqual(leader.value as? String, "chosen")
        leader.tap()
        expect(app, "poll.option.mitzi", "Mitzi, 5 votes, LEADING")
        XCTAssertEqual(leader.value as? String, "not chosen", "The vote taken back is still shown.")

        // Met by: who posted her, and "See all", her posts on the feed's
        // own card: taking the like back and liking again both count,
        // here as on Home.
        let metBy = find(app, "cat.met-by.p1")
        XCTAssertTrue(metBy.waitForExistence(timeout: patience), "Mitzi's page has no \"Met by\". \(onScreen(app))")
        reveal(metBy, in: app)
        keep(app, "cat-scrolled-\(look)")
        let seeAll = app.buttons["cat.see-all"].firstMatch
        reveal(seeAll, in: app)
        seeAll.tap()
        let heart = find(app, "like.p1")
        XCTAssertTrue(heart.waitForExistence(timeout: patience), "\"See all\" has no post. \(onScreen(app))")
        XCTAssertTrue(find(app, "menu.p1").exists, "The post under \"See all\" has no menu. \(onScreen(app))")
        XCTAssertEqual(heart.value as? String, "liked", "The cat's posts do not show the like the member gave on Home.")
        heart.tap()
        let unliked = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Like, 3"), object: heart)
        XCTAssertEqual(XCTWaiter().wait(for: [unliked], timeout: patience), .completed, "Taking the like back on a cat's posts did not count. \(onScreen(app))")
        heart.tap()
        let relike = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Like, 4"), object: heart)
        XCTAssertEqual(XCTWaiter().wait(for: [relike], timeout: patience), .completed, "A like on a cat's posts did not count. \(onScreen(app))")
        XCTAssertEqual(heart.value as? String, "liked")
        keep(app, "cat-post-\(look)")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(metBy.waitForExistence(timeout: patience), "Back from \"See all\" did not come to Mitzi's page. \(onScreen(app))")

        // What the made-up server was asked: each once, in order. App info
        // was left open on Profile earlier in the walk: back to its list.
        switchTab(app, "Social")
        let profileBack = app.navigationBars["App info"].buttons.element(boundBy: 0)
        XCTAssertTrue(profileBack.waitForExistence(timeout: patience), "Profile is not where the walk left it. \(onScreen(app))")
        profileBack.tap()
        let polled = appInfo(app)
        let votesSent = served(polled).filter { $0.hasPrefix("vote") || $0.hasPrefix("unvote") }
        // The vote card's on Home came first, then this page's.
        XCTAssertEqual(votesSent, ["vote laila", "unvote laila", "vote pilpel", "vote mitzi from pilpel", "unvote mitzi"], "Not a vote, a vote moved and a vote taken back, each once.")
        let pollTrail = polled.components(separatedBy: "stand-in server:").first ?? polled
        for line in ["poll: voted", "poll: vote taken back"] {
            XCTAssertTrue(pollTrail.contains(line), "App info did not keep \"\(line)\".")
        }
        for word in ["Pilpel", "pilpel", "Ptitim", "ptitim"] {
            XCTAssertFalse(pollTrail.contains(word), "The trail holds \"\(word)\".")
        }
        switchTab(app, "Feed")
        XCTAssertTrue(name.waitForExistence(timeout: patience), "Feed is not on Mitzi's page as it was left. \(onScreen(app))")

        // Back: the gallery, as it was left.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(find(app, "cats.search").waitForExistence(timeout: patience), "Back did not come to the gallery. \(onScreen(app))")
        XCTAssertTrue(mitzi.waitForExistence(timeout: patience), "Back on the gallery, its cats are gone. \(onScreen(app))")
        XCTAssertTrue(find(app, "gallery.c2").exists, "Back on the gallery, it is not as it was. \(onScreen(app))")

        // The cat with no name and no meeting: the web app's words for the
        // name, and nothing where the server sent nothing.
        let unnamed = find(app, "gallery.c3")
        reveal(unnamed, in: app)
        unnamed.tap()
        XCTAssertTrue(name.waitForExistence(timeout: patience), "The unnamed cat's page did not open. \(onScreen(app))")
        XCTAssertEqual(name.label, "A cat with no name yet")
        XCTAssertTrue(find(app, "cat.no-posts").waitForExistence(timeout: patience), "The unnamed cat's page does not say it has no posts. \(onScreen(app))")
        XCTAssertFalse(app.buttons["cat.see-all"].exists, "A cat with no posts offers \"See all\". \(onScreen(app))")
        for part in ["cat.bio", "cat.number.last-seen", "cat.gpa"] {
            XCTAssertFalse(find(app, part).exists, "The unnamed cat's page shows \(part), which the server did not send. \(onScreen(app))")
        }
        keep(app, "cat-unnamed-\(look)")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(mitzi.waitForExistence(timeout: patience), "Back did not come to the gallery. \(onScreen(app))")

        // The search pill, on the phone: one cat left, then none.
        let field = find(app, "cats.search")
        field.tap()
        field.typeText("Mitz")
        XCTAssertTrue(gone(find(app, "gallery.c2")), "A search for Mitzi left Shachor. \(onScreen(app))")
        XCTAssertFalse(find(app, "cats.today").exists, "A search left the cat of the day. \(onScreen(app))")
        XCTAssertTrue(mitzi.exists, "A search for Mitzi left her out. \(onScreen(app))")
        XCTAssertFalse(find(app, "gallery.c3").exists, "A search for Mitzi left the cat with no name. \(onScreen(app))")
        keep(app, "cats-search-\(look)")
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + "Garfield")
        XCTAssertTrue(gone(mitzi), "A search for Garfield left Mitzi. \(onScreen(app))")
        let none = find(app, "cats.none")
        XCTAssertTrue(none.waitForExistence(timeout: patience), "A search that finds nothing does not say so. \(onScreen(app))")
        XCTAssertTrue(app.staticTexts["No cat called “Garfield”."].exists, "A search that finds nothing does not say so in the web app's words. \(onScreen(app))")
        keep(app, "cats-search-none-\(look)")
    }

    /// Profile: a new name, which waits to be checked; a username refused
    /// under its field, which keeps what was typed; the profile photo,
    /// taken with the camera (a drawn picture with made-up EXIF), one
    /// chosen from the library refused, and removed; My posts, with the
    /// member's post being checked and an older public one; and Delete
    /// account: Cancel sends nothing, then the account goes, the sign-in
    /// screen says so, and the made-up server was asked once, with the
    /// body the API takes. App info was left open on Profile.
    private func profile(_ app: XCUIApplication, look: String) {
        let back = app.navigationBars["App info"].buttons.element(boundBy: 0)
        XCTAssertTrue(back.waitForExistence(timeout: patience), "Profile is not on App info as the walk left it. \(onScreen(app))")
        back.tap()
        XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: patience), "Back did not come to Profile. \(onScreen(app))")
        // The list is where App info left it, scrolled down past the
        // header (the photo and the large name): back up to the top.
        let me = find(app, "profile.me")
        for _ in 0..<6 where !(me.exists && me.isHittable) {
            app.swipeDown(velocity: .slow)
        }
        for row in ["profile.me","profile.name", "profile.username", "row.my-posts", "row.friends"] {
            XCTAssertTrue(find(app, row).waitForExistence(timeout: patience), "Profile has no \(row). \(onScreen(app))")
        }
        // The settings, below the fold: a list draws no row it has not
        // scrolled to.
        for row in ["row.my-proposals", "row.language", "row.appearance", "row.privacy", "row.app-info"] {
            reveal(find(app, row), in: app)
        }
        XCTAssertTrue(signOutBelow(app), "Profile has no profile.sign-out. \(onScreen(app))")

        // A new name, typed in its row: the server takes it, the member
        // sees it at once, and the row says others see it once checked.
        let nameField = app.textFields["profile.name"].firstMatch
        retype(nameField, "Tess Member")
        let pending = find(app, "profile.name-pending")
        XCTAssertTrue(pending.waitForExistence(timeout: patience), "A new name does not say it is being checked. \(onScreen(app))")
        XCTAssertEqual(pending.label, "Others see your new name once it has been checked.")
        XCTAssertTrue(find(app, "profile.me").label.contains("Tess Member"), "The new name is not the member's at once. \(onScreen(app))")
        keep(app, "profile-name-pending-\(look)")

        // A username someone has: refused under the field, in the web
        // app's words; the field keeps what was typed, the account its name.
        let usernameField = app.textFields["profile.username"].firstMatch
        retype(usernameField, "first.tester")
        let refused = find(app, "profile.username-note")
        XCTAssertTrue(refused.waitForExistence(timeout: patience), "A username taken is not said under the field. \(onScreen(app))")
        XCTAssertEqual(refused.label, "That username is taken. Try another.")
        XCTAssertEqual(usernameField.value as? String, "first.tester", "The field did not keep what was typed.")
        XCTAssertTrue(find(app, "profile.me").label.contains("@test.member"), "A refused username changed the account. \(onScreen(app))")
        keep(app, "profile-username-taken-\(look)")

        // The profile photo. None yet: the menu on it has "Take photo",
        // then "Choose from library", and nothing to remove. With drawn
        // photos the camera hands over a drawn picture that carries
        // made-up EXIF and GPS; the terms were accepted above.
        let photo = app.buttons["profile.photo"].firstMatch
        reveal(photo, in: app)
        XCTAssertEqual(photo.value as? String, "no photo", "The member has a photo to begin with. \(onScreen(app))")
        let takePhoto = openMenu(photo, in: app, until: "Take photo")
        XCTAssertTrue(item(app, "Choose from library").exists, "The menu has no \"Choose from library\". \(onScreen(app))")
        XCTAssertLessThan(takePhoto.frame.minY, item(app, "Choose from library").frame.minY, "\"Take photo\" is not first in the menu. \(onScreen(app))")
        XCTAssertFalse(item(app, "Remove photo").exists, "With no photo, the menu offers to remove one. \(onScreen(app))")
        takePhoto.tap()
        // Taken: the new photo in place, "Photo saved", and the web app's
        // words that it is being checked.
        let photoSaved = find(app, "profile.photo-said")
        XCTAssertTrue(photoSaved.waitForExistence(timeout: patience), "A photo taken does not say it was saved. \(onScreen(app))")
        XCTAssertEqual(photoSaved.label, "Photo saved")
        let photoPending = find(app, "profile.photo-pending")
        XCTAssertTrue(photoPending.waitForExistence(timeout: patience), "A new photo does not say it is being checked. \(onScreen(app))")
        XCTAssertEqual(photoPending.label, "Others see your new photo once it has been checked.")
        XCTAssertEqual(photo.value as? String, "photo, being checked", "The photo taken is not in place. \(onScreen(app))")
        keep(app, "profile-photo-taken-\(look)")

        // With a photo the menu also has "Remove photo", "Take photo" still
        // first. A picture from the library: the stand-in refuses the
        // second as the server refuses one it cannot use, said in the web
        // app's words, and the photo from before stays.
        openMenu(photo, in: app, until: "Remove photo")
        XCTAssertTrue(item(app, "Take photo").exists, "The menu has no \"Take photo\". \(onScreen(app))")
        XCTAssertTrue(item(app, "Choose from library").exists, "The menu has no \"Choose from library\". \(onScreen(app))")
        XCTAssertLessThan(item(app, "Take photo").frame.minY, item(app, "Choose from library").frame.minY, "\"Take photo\" is not first in the menu. \(onScreen(app))")
        keep(app, "profile-photo-menu-\(look)")
        item(app, "Choose from library").tap()
        let photoNote = find(app, "profile.photo-note")
        XCTAssertTrue(photoNote.waitForExistence(timeout: patience), "A refused photo is not said. \(onScreen(app))")
        XCTAssertFalse(find(app, "profile.photo-said").exists, "A refused photo still says the last one was saved. \(onScreen(app))")
        XCTAssertEqual(photoNote.label, "That picture could not be used. Try another one.", "The refusal is not in the web app's words.")
        XCTAssertEqual(photo.value as? String, "photo, being checked", "A refused photo took the old one's place. \(onScreen(app))")
        XCTAssertFalse(find(app, "profile.photo-retry").exists, "A photo refused for good offers to send it again. \(onScreen(app))")
        keep(app, "profile-photo-refused-\(look)")

        // "Remove photo": the system's confirmation, then the profile with
        // no photo.
        let removeItem = openMenu(photo, in: app, until: "Remove photo")
        removeItem.tap()
        let removing = app.alerts["Remove your profile photo?"]
        XCTAssertTrue(removing.waitForExistence(timeout: patience), "Remove photo did not ask first. \(onScreen(app))")
        answer(removing, "Remove photo")
        XCTAssertTrue(gone(removing), "The confirmation stayed after Remove photo.")
        let noPhoto = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "no photo"), object: photo)
        XCTAssertEqual(XCTWaiter().wait(for: [noPhoto], timeout: patience), .completed, "After removing, the profile still has a photo. \(onScreen(app))")
        XCTAssertFalse(find(app, "profile.photo-pending").exists, "A removed photo still says it is being checked. \(onScreen(app))")
        keep(app, "profile-photo-removed-\(look)")

        // My posts, from the Posts counter: two, the one being checked
        // says so, the public one says nothing.
        let postsCounter = find(app, "row.my-posts")
        reveal(postsCounter, in: app)
        let counted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "2"), object: postsCounter)
        XCTAssertEqual(XCTWaiter().wait(for: [counted], timeout: patience), .completed, "The Posts counter is not the member's two posts. \(onScreen(app))")
        postsCounter.tap()
        let checking = find(app, "post.state.p2")
        XCTAssertTrue(checking.waitForExistence(timeout: patience), "My posts does not mark the post being checked. \(onScreen(app))")
        XCTAssertEqual(checking.label, "Being checked")
        keep(app, "my-posts-\(look)")
        let older = find(app, "menu.p4")
        reveal(older, in: app)
        XCTAssertFalse(find(app, "post.state.p4").exists, "A public post is marked. \(onScreen(app))")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: patience), "Back did not come to Profile. \(onScreen(app))")

        // Delete account, last: the system's confirmation with the plan's
        // sentence. Cancel sends nothing.
        let deleteRow = app.buttons["profile.delete-account"].firstMatch
        reveal(deleteRow, in: app)
        deleteRow.tap()
        let asked = app.alerts["Delete your account?"]
        XCTAssertTrue(asked.waitForExistence(timeout: patience), "Delete account did not ask first. \(onScreen(app))")
        let sentence = "Your posts, badges, points and friends will be removed for good. The cat photos you took stay with the cats' records, with nothing left that points to you."
        // XCUITest refuses an identifier over 128 characters: the sentence
        // is asked for by its label instead.
        XCTAssertTrue(asked.staticTexts.matching(NSPredicate(format: "label == %@", sentence)).firstMatch.exists, "The confirmation does not say what goes and what stays. \(onScreen(app))")
        keep(app, "delete-account-\(look)")
        answer(asked, "Cancel")
        XCTAssertTrue(gone(asked), "The confirmation stayed after Cancel.")
        let cancelled = appInfo(app)
        XCTAssertFalse(served(cancelled).contains { $0.hasPrefix("delete me") }, "Cancel sent the deletion: \(served(cancelled))")
        app.navigationBars["App info"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: patience), "Back did not come to Profile. \(onScreen(app))")

        // Confirmed: the account is being deleted, and the sign-in screen
        // says so in one line.
        reveal(deleteRow, in: app)
        deleteRow.tap()
        XCTAssertTrue(asked.waitForExistence(timeout: patience), "Delete account did not ask the second time. \(onScreen(app))")
        answer(asked, "Delete account")
        let signIn = find(app, "sign-in.google")
        XCTAssertTrue(signIn.waitForExistence(timeout: patience), "After deleting, the sign-in screen did not come up. \(onScreen(app))")
        XCTAssertEqual(find(app, "sign-in.note").label, "Your account is being deleted.", "The sign-in screen does not say the account is being deleted.")
        keep(app, "signed-out-deleted-\(look)")

        // What the made-up server was asked, from App info on the sign-in
        // screen: the deletion once, with {"confirm": "delete"}.
        app.buttons["App info"].firstMatch.tap()
        let text = find(app, "app-info.text")
        XCTAssertTrue(text.waitForExistence(timeout: patience), "App info did not open from the sign-in screen.")
        let shown = text.label + "\n" + (text.value as? String ?? "")
        let asks = served(shown)
        XCTAssertEqual(asks.filter { $0.hasPrefix("delete me") }, ["delete me confirm delete"], "Not one deletion, as the API takes it: \(asks)")
        XCTAssertEqual(asks.filter { $0.hasPrefix("rename") || $0.hasPrefix("username") }, ["rename", "username name_taken"], "Not one name and one username: \(asks)")
        // The photo: the three calls in order, once each for each picture,
        // the second refused; then one removal.
        let avatarCalls = asks.filter { $0.hasPrefix("avatar") }
        XCTAssertEqual(
            avatarCalls.map { $0.hasPrefix("avatar upload") ? String($0.prefix(15)) : $0 },
            ["avatar start 1", "avatar upload 1", "avatar complete 1", "avatar start 2", "avatar upload 2", "avatar complete 2 bad_photo", "avatar remove"],
            "Not the photo's calls in order, once each: \(avatarCalls)"
        )
        // What storage was sent, read from the bytes: a JPEG of at most
        // 200,000 bytes, square, at most 512 px a side, with no EXIF, XMP
        // or IPTC segment, from a picture 1200 by 900 that carried them.
        for sent in avatarCalls where sent.hasPrefix("avatar upload") {
            let words = sent.components(separatedBy: " ")
            XCTAssertEqual(words.count, 9, "The upload's record cannot be read: \(sent)")
            guard words.count == 9 else { continue }
            XCTAssertEqual(words[3], "jpeg", "The photo sent is not a JPEG: \(sent)")
            XCTAssertLessThanOrEqual(Int(words[4]) ?? .max, 200_000, "The photo sent is over 200,000 bytes: \(sent)")
            let sides = words[6].components(separatedBy: "x").compactMap { Int($0) }
            XCTAssertEqual(sides.count, 2, "The photo sent has no size: \(sent)")
            XCTAssertEqual(sides.first, sides.last, "The photo sent is not square: \(sent)")
            XCTAssertLessThanOrEqual(sides.first ?? .max, 512, "The photo sent is over 512 px a side: \(sent)")
            XCTAssertEqual(words[8], "none", "The photo sent still carries EXIF, XMP or IPTC: \(sent)")
        }
        let trail = shown.components(separatedBy: "stand-in server:").first ?? shown
        for line in [
            "profile: name saved",
            "profile: username refused (name_taken)",
            "my posts: 2 posts",
            "account: delete asked",
            "account: delete cancelled",
            "account: deleting",
            "upload: everything waiting dropped",
            "profile photo: camera",
            "profile photo: taken",
            "avatar: chosen",
            "avatar: made ready, ",
            "avatar: refused (bad_photo)",
            "avatar: removed",
        ] {
            XCTAssertTrue(trail.contains(line), "App info did not keep \"\(line)\".")
        }
        for word in ["Tess", "first.tester"] {
            XCTAssertFalse(trail.contains(word), "The trail holds \"\(word)\".")
        }
    }

    /// My proposals, a launch of its own after Scan a cat's (out of the
    /// account's test, #180: on a slow Mac it ran 9 min 30 s of its ten):
    /// the list from Profile, then what App info kept and the server was
    /// asked; then the launch with none.
    private func myProposalsLaunch(look: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-look", look]
        app.launch()
        openProfile(app)
        myProposals(app, look: look)
        let shown = appInfo(app)
        let asks = served(shown)
        let trail = shown.components(separatedBy: "stand-in server:").first ?? shown
        for line in ["my proposals: opened", "my proposals: 5 listed", "my proposals: opened a cat"] {
            XCTAssertTrue(trail.contains(line), "App info did not keep \"\(line)\".")
        }
        for word in ["Tofu", "Pecan", "Biscuit", "Crumb", "01JC"] {
            XCTAssertFalse(trail.contains(word), "The trail holds \"\(word)\".")
        }
        XCTAssertEqual(asks.filter { $0 == "my proposals" }.count, 1, "My proposals was not read once: \(asks)")
        app.terminate()
        myProposalsNone(look: look)
    }

    /// My proposals, from Profile: the made-up member's five, newest first,
    /// each with its name idea (or "No name idea"), when it was sent, the
    /// place when this app knows it, and its status in the planner's words;
    /// the status this app does not know has no status line. The merged
    /// one names Shachor; the approved one opens the cat it became, and
    /// the rejected one opens nothing.
    private func myProposals(_ app: XCUIApplication, look: String) {
        let row = find(app, "row.my-proposals")
        XCTAssertTrue(row.waitForExistence(timeout: patience), "Profile has no My proposals row. \(onScreen(app))")
        reveal(row, in: app)
        row.tap()
        XCTAssertTrue(app.navigationBars["My proposals"].waitForExistence(timeout: patience), "My proposals did not open. \(onScreen(app))")
        let open = find(app, "proposal.01JC0000000000000000000PR4")
        let approved = find(app, "proposal.01JC0000000000000000000PR3")
        let merged = find(app, "proposal.01JC0000000000000000000PR2")
        let rejected = find(app, "proposal.01JC0000000000000000000PR1")
        let unknown = find(app, "proposal.proposal-4")
        XCTAssertTrue(open.waitForExistence(timeout: patience), "My proposals does not list the open one. \(onScreen(app))")
        for (part, says) in [
            (open, ["Tofu", "Sent ", "Student Union", "Waiting for an admin to look"]),
            (approved, ["No name idea", "Dorms", "Added as a new cat"]),
            (merged, ["Pecan", "Building 96 · Engineering", "It is a cat we already know"]),
            (rejected, ["Biscuit", "Not added"]),
        ] {
            for words in says {
                XCTAssertTrue(part.label.contains(words), "\(part.identifier) does not say \"\(words)\": \(part.label)")
            }
        }
        // The merged one names the cat it is, once the cats are read.
        let named = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "Shachor"), object: merged)
        XCTAssertEqual(XCTWaiter().wait(for: [named], timeout: patience), .completed, "The merged one does not name its cat. \(merged.label)")
        // An unknown place and an unknown status: nothing, never the word.
        XCTAssertFalse(rejected.label.contains("old-quad"), "A place this app does not know is shown: \(rejected.label)")
        reveal(unknown, in: app)
        XCTAssertTrue(unknown.label.hasPrefix("Crumb"), "The proposal with a status this app does not know is not drawn. \(onScreen(app))")
        XCTAssertFalse(unknown.label.contains("withdrawn") || unknown.label.contains("Sent"), "A status or a time the server did not give is shown: \(unknown.label)")
        for words in ["Waiting for an admin to look", "Added as a new cat", "It is a cat we already know", "Not added"] {
            XCTAssertFalse(unknown.label.contains(words), "A status this app does not know is said as one it knows: \(unknown.label)")
        }
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "withdrawn")).firstMatch.exists, "A status's raw word is on screen. \(onScreen(app))")
        // Newest first.
        reveal(open, in: app)
        let tops = [open, approved, merged, rejected].map(\.frame.minY)
        XCTAssertEqual(tops, tops.sorted(), "The proposals are not newest first.")
        keep(app, "my-proposals-\(look)")

        // The rejected one opens nothing.
        rejected.tap()
        XCTAssertTrue(app.navigationBars["My proposals"].exists, "A rejected proposal opened a page. \(onScreen(app))")
        XCTAssertFalse(find(app, "cat.name").exists, "A rejected proposal opened a cat. \(onScreen(app))")

        // The approved one opens the cat it became.
        approved.tap()
        let name = find(app, "cat.name")
        XCTAssertTrue(name.waitForExistence(timeout: patience), "The approved proposal did not open its cat. \(onScreen(app))")
        XCTAssertEqual(name.label, "A cat with no name yet")
        keep(app, "cat-from-proposal-\(look)")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["My proposals"].waitForExistence(timeout: patience), "Back did not come to My proposals. \(onScreen(app))")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: patience), "Back did not come to Profile. \(onScreen(app))")
    }

    /// A launch of its own under "-noProposals": My proposals says the
    /// member has added none yet, and how to.
    private func myProposalsNone(look: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-look", look, "-noProposals"]
        app.launch()
        openProfile(app)
        let row = find(app, "row.my-proposals")
        XCTAssertTrue(row.waitForExistence(timeout: patience), "Profile has no My proposals row. \(onScreen(app))")
        reveal(row, in: app)
        row.tap()
        expect(app, "my-proposals.none", "You have not added a new cat yet. Scan a cat that isn't here to add one.")
        XCTAssertFalse(find(app, "proposal.01JC0000000000000000000PR4").exists, "A member with no proposals has one listed. \(onScreen(app))")
        keep(app, "my-proposals-none-\(look)")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: patience), "Back did not come to Profile. \(onScreen(app))")
        let trail = appInfo(app)
        XCTAssertTrue(trail.contains("my proposals: 0 listed"), "App info did not keep \"my proposals: 0 listed\".")
        app.terminate()
    }

    /// An item of an open menu, found by its words.
    private func item(_ app: XCUIApplication, _ words: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", words)).firstMatch
    }

    /// Opens a menu by its button and answers its item `words`. On a slow
    /// simulator a tap sent while a list still glides after a scroll can
    /// be lost, and the menu stays shut: "A friend's menu has no Remove
    /// from friends", with the friend's button right there (2026-11-30).
    /// So the button is tapped once it can be, and once more only if the
    /// item has not come after the walk's patience and the button can
    /// still be tapped, which it cannot behind an open menu.
    @discardableResult
    private func openMenu(_ button: XCUIElement, in app: XCUIApplication, until words: String) -> XCUIElement {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: button)
        XCTAssertEqual(XCTWaiter().wait(for: [ready], timeout: patience), .completed, "\(button) cannot be tapped. \(onScreen(app))")
        button.tap()
        let entry = item(app, words)
        if !entry.waitForExistence(timeout: patience), button.isHittable {
            button.tap()
        }
        XCTAssertTrue(entry.waitForExistence(timeout: patience), "\(button.label)'s menu has no \(words). \(onScreen(app))")
        return entry
    }

    /// Taps a button that opens a page, as `openMenu` opens a menu: once it
    /// can be tapped, and once more only if `shows` has not come after the
    /// walk's patience and the button can still be tapped, which it cannot
    /// under the page it opened. A slow Mac lost the tap on "Which cat?"
    /// just after "Sent: 1 photo", the button right there (2026-12-01);
    /// Scan's steps (Ready, Meet, Post) are each such a tap.
    private func tapUntil(_ button: XCUIElement, in app: XCUIApplication, shows: XCUIElement) {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: button)
        XCTAssertEqual(XCTWaiter().wait(for: [ready], timeout: patience), .completed, "\(button) cannot be tapped. \(onScreen(app))")
        button.tap()
        if !shows.waitForExistence(timeout: patience), button.isHittable {
            button.tap()
        }
    }

    /// Puts the cursor at the end of a field's text (the end is on the
    /// right: the profile's fields are aligned there), deletes what is
    /// there and types `text` and "done". A text wider than its field (a
    /// whole invite link) shows its start, so the tap lands in the middle
    /// and the deletes leave its tail: the field is tapped and emptied
    /// again until nothing is left.
    private func retype(_ field: XCUIElement, _ text: String) {
        XCTAssertTrue(field.waitForExistence(timeout: patience), "\(field) is not there.")
        func left() -> Int {
            let value = field.value as? String ?? ""
            return value == field.placeholderValue ? 0 : value.count
        }
        var tries = 0
        repeat {
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: left() + 2))
            tries += 1
        } while left() > 0 && tries < 4
        XCTAssertEqual(left(), 0, "\(field) could not be emptied: \(field.value ?? "")")
        field.typeText(text + "\n")
    }

    func testFriendsInLight() {
        friends(look: "light")
    }

    func testFriendsInDark() {
        friends(look: "dark")
    }

    // A test of its own since 2026-11-29: in the friends walk it took that
    // test past its eight minutes on a slow Mac, and the TestFlight build
    // of that morning failed with every step passing.
    // Achievements and their failure follow, launches of their own: the
    // every-screen walk was cut off at ten minutes on a slow Mac (#180),
    // and this test was the shortest, under two.
    func testInviteBeforeTermsInLight() {
        inviteBeforeTerms(look: "light")
        achievementsLaunch(look: "light")
        achievementsFailed(look: "light")
    }

    func testInviteBeforeTermsInDark() {
        inviteBeforeTerms(look: "dark")
        achievementsLaunch(look: "dark")
        achievementsFailed(look: "dark")
    }

    /// The usual first invite of a new tester, a launch and a test of its
    /// own: the terms not accepted yet, a friend's link pasted. The sheet
    /// asks the terms over itself (the root's dialog stays down while it
    /// is up, so only one holds the question); accepting them makes the
    /// friend, once, and closes the sheet.
    private func inviteBeforeTerms(look: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-look", look, "-termsRequired"]
        app.launch()
        openFriends(app)
        let invite = app.buttons["friends.invite"].firstMatch
        XCTAssertTrue(invite.waitForExistence(timeout: patience), "The friends page has no Add friends. \(onScreen(app))")
        invite.tap()
        let link = find(app, "invite.link")
        XCTAssertTrue(link.waitForExistence(timeout: patience), "Add friends did not open. \(onScreen(app))")
        let friendsLink = link.label.replacingOccurrences(of: "mykey23456", with: "newmate234")
        retype(app.textFields["invite.field"].firstMatch, friendsLink)

        let terms = app.alerts["Before you post"]
        XCTAssertTrue(terms.waitForExistence(timeout: patience), "A link pasted before the terms did not ask for them. \(onScreen(app))")
        XCTAssertEqual(app.alerts.count, 1, "More than one terms' dialog is up. \(onScreen(app))")
        keep(app, "invite-terms-\(look)")
        answer(terms, "Accept and go on")
        XCTAssertTrue(gone(terms), "The terms' dialog stayed after Accept. \(onScreen(app))")
        XCTAssertTrue(gone(link), "Add friends stayed after the terms and a friend's link. \(onScreen(app))")
        expect(app, "friends.added", "You and Fifth Tester are friends now")
        // This launch's member has five friends, so the new one's row is
        // below the screen's edge, and a list does not make a row it has
        // not drawn: scrolled to first, as the other walks do.
        let fifth = find(app, "friend.u-e")
        reveal(fifth, in: app)
        XCTAssertTrue(fifth.exists, "The new friend is not in the list. \(onScreen(app))")

        let shown = appInfo(app)
        let asked = served(shown)
        XCTAssertEqual(asked.filter { $0.hasPrefix("invite accept") }, ["invite accept newmate234"], "Not one accept of the friend's code: \(asked)")
        let trail = shown.components(separatedBy: "stand-in server:").first ?? shown
        for line in ["terms: asked", "terms: accepted", "invite: accepted"] {
            XCTAssertTrue(trail.contains(line), "App info did not keep \"\(line)\".")
        }
        XCTAssertFalse(trail.contains("terms: declined"), "The terms were refused without a tap. \(trail)")
        app.terminate()
    }

    /// Friends, a launch of its own: Social's podium of this month; the
    /// ranked list from Profile's Friends counter, this month and in all,
    /// the member's own row among them; a friend's menu, held down; Remove
    /// and Block, each cancelled first and then confirmed; Report with a
    /// person as its target; a friend's page with its counters and posts,
    /// and the page of one who left; Add friends (the member's link, Copy
    /// link, and links pasted: not a link, their own, a dead one, a
    /// friend's whole link and the same code alone); then what the made-up
    /// server was asked, and the search, pulled down, that finds nobody.
    private func friends(look: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-look", look]
        app.launch()

        // Social's podium, this month: First Tester first, the member
        // second as "You", as the stand-in answers.
        socialRoot(app)
        let first = find(app, "podium.1")
        XCTAssertTrue(first.waitForExistence(timeout: patience), "Social has no podium. \(onScreen(app))")
        XCTAssertEqual(first.label, "1. First Tester, 6 cats")
        XCTAssertEqual(find(app, "podium.2").label, "2. You, 4 cats", "The member is not on the podium as \"You\".")
        XCTAssertEqual(find(app, "podium.3").label, "3. Second Tester, 2 cats")

        // The ranked list, from Profile's Friends counter: everyone, the
        // member among them, in the stand-in's order.
        openProfile(app)
        let counter = find(app, "row.friends")
        XCTAssertTrue(counter.waitForExistence(timeout: patience), "Profile has no Friends counter. \(onScreen(app))")
        let counted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "4"), object: counter)
        XCTAssertEqual(XCTWaiter().wait(for: [counted], timeout: patience), .completed, "The Friends counter is not the member's four friends. \(onScreen(app))")
        tapUntil(counter, in: app, shows: app.navigationBars["Friends"])
        XCTAssertTrue(app.navigationBars["Friends"].waitForExistence(timeout: patience), "The Friends counter did not open Friends. \(onScreen(app))")
        let firstRow = find(app, "friend.u-a")
        XCTAssertTrue(firstRow.waitForExistence(timeout: patience), "The friends list has no First Tester. \(onScreen(app))")
        XCTAssertEqual(firstRow.label, "1. First Tester, @first.tester, 6 cats")
        XCTAssertEqual(find(app, "friend.u-test").label, "2. You, @test.member, 4 cats", "The member's own row is not in the list as \"You\".")
        XCTAssertEqual(find(app, "friend.u-b").label, "3. Second Tester, @second.tester, 2 cats")
        keep(app, "friends-\(look)")

        // All time: another order, the stand-in's.
        app.segmentedControls.buttons["All time"].firstMatch.tap()
        expect(app, "friend.u-b", "1. Second Tester, @second.tester, 14 cats")
        XCTAssertEqual(find(app, "friend.u-a").label, "2. First Tester, @first.tester, 9 cats")
        XCTAssertEqual(find(app, "friend.u-test").label, "3. You, @test.member, 7 cats")
        let order = ["u-b", "u-a", "u-test", "u-c", "u-d"].map { find(app, "friend.\($0)") }
        for (above, below) in zip(order, order.dropFirst()) {
            reveal(below, in: app)
            XCTAssertLessThan(above.frame.minY, below.frame.minY, "The list is not in the stand-in's order. \(onScreen(app))")
        }
        keep(app, "friends-all-time-\(look)")

        // A friend's menu, held down: Remove from friends, Block, and Report.
        let third = find(app, "friend.u-c")
        reveal(third, in: app)
        let removeItem = holdMenu(third, in: app, until: "Remove from friends")
        XCTAssertTrue(item(app, "Block").exists, "A friend's menu has no Block. \(onScreen(app))")
        XCTAssertTrue(item(app, "Report").exists, "A friend's menu has no Report. \(onScreen(app))")
        keep(app, "friends-menu-\(look)")

        // Remove: the system's confirmation. Cancel leaves them; Remove
        // takes them off the list.
        removeItem.tap()
        let removing = app.alerts["Remove Third Tester from friends?"]
        XCTAssertTrue(removing.waitForExistence(timeout: patience), "Remove did not ask first. \(onScreen(app))")
        keep(app, "friends-remove-\(look)")
        answer(removing, "Cancel")
        XCTAssertTrue(gone(removing), "The confirmation stayed after Cancel.")
        XCTAssertTrue(find(app, "friend.u-c").exists, "Cancel took the friend off the list. \(onScreen(app))")
        holdMenu(third, in: app, until: "Remove from friends").tap()
        XCTAssertTrue(removing.waitForExistence(timeout: patience), "Remove did not ask the second time. \(onScreen(app))")
        answer(removing, "Remove")
        XCTAssertTrue(gone(find(app, "friend.u-c")), "A friend removed is still in the list. \(onScreen(app))")
        keep(app, "friends-removed-\(look)")

        // Block: the same, with its own words.
        let second = find(app, "friend.u-b")
        reveal(second, in: app)
        holdMenu(second, in: app, until: "Block").tap()
        let blocking = app.alerts["Block Second Tester?"]
        XCTAssertTrue(blocking.waitForExistence(timeout: patience), "Block did not ask first. \(onScreen(app))")
        answer(blocking, "Cancel")
        XCTAssertTrue(gone(blocking), "The confirmation stayed after Cancel.")
        XCTAssertTrue(find(app, "friend.u-b").exists, "Cancel blocked the friend. \(onScreen(app))")
        holdMenu(second, in: app, until: "Block").tap()
        XCTAssertTrue(blocking.waitForExistence(timeout: patience), "Block did not ask the second time. \(onScreen(app))")
        answer(blocking, "Block")
        XCTAssertTrue(gone(find(app, "friend.u-b")), "A friend blocked is still in the list. \(onScreen(app))")

        // Report: the report sheet, for a person.
        reveal(firstRow, in: app)
        holdMenu(firstRow, in: app, until: "Report").tap()
        XCTAssertTrue(app.navigationBars["Report First Tester"].waitForExistence(timeout: patience), "The report sheet is not about the person. \(onScreen(app))")
        let harassment = find(app, "reason.harassment")
        XCTAssertTrue(harassment.waitForExistence(timeout: patience), "The report sheet has no reasons. \(onScreen(app))")
        harassment.tap()
        app.buttons["report.send"].firstMatch.tap()
        let thanks = find(app, "report.thanks")
        XCTAssertTrue(thanks.waitForExistence(timeout: patience), "Reporting a person did not say thank you. \(onScreen(app))")
        find(app, "report.done").tap()
        XCTAssertTrue(thanks.waitForNonExistence(timeout: patience), "Done did not close the report. \(onScreen(app))")

        // A friend's page: the counters, and their post on the feed's card.
        reveal(firstRow, in: app)
        firstRow.tap()
        let found = find(app, "person.stat.found")
        XCTAssertTrue(found.waitForExistence(timeout: patience), "A friend's page did not open. \(onScreen(app))")
        XCTAssertEqual(found.label, "9 cats found")
        XCTAssertTrue(find(app, "person.stat.since").label.hasPrefix("Friends since "), "A friend's page does not say since when. \(onScreen(app))")
        XCTAssertEqual(find(app, "person.stat.mutual").label, "2 friends in common")
        XCTAssertFalse(find(app, "person.you").exists, "A friend's page says it is the member's. \(onScreen(app))")
        XCTAssertTrue(find(app, "like.p1").waitForExistence(timeout: patience), "A friend's page has no post. \(onScreen(app))")
        XCTAssertTrue(find(app, "person.menu").exists, "A friend's page has no menu. \(onScreen(app))")
        keep(app, "person-\(look)")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // One who left between the list and the tap: the web app's words.
        let leaving = find(app, "friend.u-d")
        XCTAssertTrue(leaving.waitForExistence(timeout: patience), "Back did not come to the friends page. \(onScreen(app))")
        reveal(leaving, in: app)
        leaving.tap()
        let left = find(app, "person.gone")
        XCTAssertTrue(left.waitForExistence(timeout: patience), "A person not here any more is not said. \(onScreen(app))")
        XCTAssertEqual(left.label, "This person is not here any more.")
        XCTAssertFalse(find(app, "person.menu").exists, "A page of nobody has a menu. \(onScreen(app))")
        keep(app, "person-gone-\(look)")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // Add friends, from the circle in the bar: the invite card with
        // Share (the system's sheet, only found here), the member's link,
        // Copy link and the field.
        XCTAssertTrue(find(app, "friend.u-a").waitForExistence(timeout: patience), "Back did not come to the friends page. \(onScreen(app))")
        let invite = app.buttons["friends.invite"].firstMatch
        invite.tap()
        let link = find(app, "invite.link")
        XCTAssertTrue(link.waitForExistence(timeout: patience), "Add friends did not open. \(onScreen(app))")
        XCTAssertTrue(app.navigationBars["Add friends"].exists, "Add friends is not called so. \(onScreen(app))")
        let ownLink = link.label
        XCTAssertTrue(ownLink.hasPrefix("https://") && ownLink.hasSuffix("/app.html?invite=mykey23456"), "The link is not the member's: \(ownLink)")
        XCTAssertTrue(app.buttons["invite.share"].firstMatch.exists, "Add friends has no Share. \(onScreen(app))")
        XCTAssertTrue(app.staticTexts["Invite with a link"].exists && app.staticTexts["They join as your friend"].exists, "The invite card is not in the design's words. \(onScreen(app))")
        let paste = app.textFields["invite.field"].firstMatch
        XCTAssertTrue(paste.exists, "Add friends has no field for a link. \(onScreen(app))")
        expect(app, "invite.copy", "Copy link")
        keep(app, "invite-\(look)")
        app.buttons["invite.copy"].firstMatch.tap()
        expect(app, "invite.copy", "Copied")
        expect(app, "invite.copy", "Copy link")

        // Pasted: text that is neither a link nor a code sends nothing;
        // the member's own link, and a dead code, each say why.
        retype(paste, "not a link!")
        expect(app, "invite.said", "That link does not work.")
        retype(paste, ownLink)
        expect(app, "invite.said", "That is your own link.")
        keep(app, "invite-own-\(look)")
        retype(paste, "deadkey234")
        expect(app, "invite.said", "That link does not work.")
        keep(app, "invite-gone-\(look)")

        // A friend's whole link: friends now, back on the friends page,
        // which reads again with them in it.
        retype(paste, ownLink.replacingOccurrences(of: "mykey23456", with: "newmate234"))
        XCTAssertTrue(gone(link), "Add friends stayed after a friend was made. \(onScreen(app))")
        expect(app, "friends.added", "You and Fifth Tester are friends now")
        let fifth = find(app, "friend.u-e")
        XCTAssertTrue(fifth.waitForExistence(timeout: patience), "The new friend is not in the list. \(onScreen(app))")
        keep(app, "friends-after-invite-\(look)")

        // The same code alone: friends already, the same answer.
        invite.tap()
        XCTAssertTrue(link.waitForExistence(timeout: patience), "Add friends did not open again. \(onScreen(app))")
        retype(app.textFields["invite.field"].firstMatch, "newmate234")
        XCTAssertTrue(gone(link), "Add friends stayed after a friend's code. \(onScreen(app))")
        expect(app, "friends.added", "You and Fifth Tester are friends now")

        // What the made-up server was asked: each once, Cancel nothing.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let shown = appInfo(app)
        let asked = served(shown)
        XCTAssertEqual(asked.filter { $0.hasPrefix("unfriend") }, ["unfriend u-c"], "Not one DELETE /friends of the friend removed: \(asked)")
        XCTAssertEqual(asked.filter { $0.hasPrefix("block") }, ["block u-b"], "Not one PUT /blocks of the friend blocked: \(asked)")
        XCTAssertEqual(asked.filter { $0.hasPrefix("report") }, ["report user u-a harassment"], "Not one report of a user: \(asked)")
        // A whole link and the code alone sent the same code, once each;
        // the text that was neither sent nothing.
        XCTAssertEqual(
            asked.filter { $0.hasPrefix("invite accept") },
            ["invite accept mykey23456", "invite accept deadkey234", "invite accept newmate234", "invite accept newmate234"],
            "The invites accepted are not the codes pasted: \(asked)"
        )
        let trail = shown.components(separatedBy: "stand-in server:").first ?? shown
        for line in [
            "friends: 5 people (month)",
            "friends: 5 people (all)",
            "friends: remove cancelled",
            "friends: removed",
            "block: cancelled",
            "block: sent",
            "report: sent (user)",
            "person: opened",
            "person: gone",
            "invite: copied",
            "invite: not a link",
            "invite: refused (own_invite)",
            "invite: refused (gone)",
            "invite: accepted",
        ] {
            XCTAssertTrue(trail.contains(line), "App info did not keep \"\(line)\".")
        }
        for word in ["Tester", "tester", "u-a", "u-b", "u-c", "u-d", "u-e", "invite=", "mykey23456", "deadkey234", "newmate234"] {
            XCTAssertFalse(trail.contains(word), "The trail holds \"\(word)\".")
        }

        // The search, on the phone, last: it leaves the keyboard up. It is
        // hidden until the list is pulled down (§16b). Three friends are
        // left, and a search that finds none says so.
        app.navigationBars["App info"].buttons.element(boundBy: 0).tap()
        openFriends(app)
        XCTAssertTrue(find(app, "friend.u-a").waitForExistence(timeout: patience), "The friends page did not open again. \(onScreen(app))")
        let field = app.searchFields.firstMatch
        for _ in 0..<3 where !(field.exists && field.isHittable) {
            app.swipeDown(velocity: .slow)
        }
        XCTAssertTrue(field.exists && field.isHittable, "Pulled down, the friends page has no search field. \(onScreen(app))")
        field.tap()
        field.typeText("Nobody")
        XCTAssertTrue(gone(find(app, "friend.u-a")), "A search for nobody left a friend. \(onScreen(app))")
        expect(app, "friends.none", "No friends match “Nobody”.")
        keep(app, "friends-search-none-\(look)")
        app.terminate()
    }

    /// From Social, the Friends card's "Friends ›".
    private func openFriends(_ app: XCUIApplication) {
        socialRoot(app)
        let header = app.buttons["social.friends"].firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: patience), "Social has no way to Friends. \(onScreen(app))")
        let page = app.navigationBars["Friends"]
        tapUntil(header, in: app, shows: page)
        XCTAssertTrue(page.waitForExistence(timeout: patience), "Friends did not open. \(onScreen(app))")
    }

    /// Holds a row down until its menu shows `words`, as `openMenu` taps
    /// a menu's button: once it can be, and once more only if the item has
    /// not come after the walk's patience.
    @discardableResult
    private func holdMenu(_ row: XCUIElement, in app: XCUIApplication, until words: String) -> XCUIElement {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: row)
        XCTAssertEqual(XCTWaiter().wait(for: [ready], timeout: patience), .completed, "\(row) cannot be held. \(onScreen(app))")
        row.press(forDuration: 1.2)
        let entry = item(app, words)
        if !entry.waitForExistence(timeout: patience), row.isHittable {
            row.press(forDuration: 1.2)
        }
        XCTAssertTrue(entry.waitForExistence(timeout: patience), "\(row.label)'s menu has no \(words). \(onScreen(app))")
        return entry
    }

    // A test pair of its own (#172): the friends walk is near its limit
    // already on a slow Mac. Feeding joined it (#177): the walk's cat page
    // is long already, both are short launches of their own, and the step's
    // limit holds thirteen tests, no more (.github/workflows/ios.yml, an
    // owner path). The map joined it too (#188), a launch after the
    // feeding's, rather than a fourteenth test.
    func testBlockedAndFeedingInLight() {
        blocked(look: "light")
        feeding(look: "light")
        mapLaunch(look: "light")
    }

    func testBlockedAndFeedingInDark() {
        blocked(look: "dark")
        feeding(look: "dark")
        mapLaunch(look: "dark")
    }

    /// Blocked people, a launch of its own: nobody blocked yet; Second
    /// Tester blocked from their page, opened from their post in the feed,
    /// and the post gone; in Blocked people, Unblock; and their post back
    /// in the feed. Then what the made-up server was asked.
    private func blocked(look: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-look", look]
        app.launch()
        XCTAssertTrue(atFeed(app), "The app did not open on Home. \(onScreen(app))")
        XCTAssertTrue(find(app, "like.p1").waitForExistence(timeout: patience), "The feed did not show its first post. \(onScreen(app))")
        // Second Tester's post, the last: scrolled to, as a list does not
        // make a card it has not drawn.
        let post = find(app, "like.p3")
        reveal(post, in: app)

        // Nobody blocked yet: the web app's sentence.
        openBlocked(app)
        expect(app, "blocked.none", "You have not blocked anyone.")
        expect(app, "blocked.lead", "People you blocked do not see your posts or your page, and you do not see theirs.")
        keep(app, "blocked-none-\(look)")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // Blocked from their page, opened from their post: the page goes
        // and so does their post.
        switchTab(app, "Feed")
        let author = find(app, "author.p3")
        reveal(author, in: app)
        author.tap()
        let menu = app.buttons["person.menu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: patience), "Second Tester's page has no menu. \(onScreen(app))")
        openMenu(menu, in: app, until: "Block").tap()
        let blocking = app.alerts["Block Second Tester?"]
        XCTAssertTrue(blocking.waitForExistence(timeout: patience), "Block did not ask first. \(onScreen(app))")
        answer(blocking, "Block")
        XCTAssertTrue(atFeed(app), "A person blocked left their page up. \(onScreen(app))")
        XCTAssertTrue(gone(post), "A person blocked still has their post in the feed. \(onScreen(app))")

        // In Blocked people, with Unblock; the row is not a link.
        openBlocked(app)
        let row = find(app, "blocked.u-b")
        XCTAssertTrue(row.waitForExistence(timeout: patience), "The person blocked is not in Blocked people. \(onScreen(app))")
        XCTAssertEqual(row.label, "Second Tester, @second.tester")
        let unblock = app.buttons["unblock.u-b"].firstMatch
        XCTAssertTrue(unblock.exists, "The row has no Unblock. \(onScreen(app))")
        XCTAssertFalse(find(app, "blocked.none").exists, "A list with someone says nobody is blocked. \(onScreen(app))")
        keep(app, "blocked-\(look)")

        // Unblock: the row goes and the page says so; nothing says friends.
        unblock.tap()
        expect(app, "blocked.lifted", "Second Tester is unblocked")
        XCTAssertTrue(gone(row), "A person unblocked is still in the list. \(onScreen(app))")
        expect(app, "blocked.none", "You have not blocked anyone.")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "friends")).firstMatch.exists,
                       "Unblocking says they are friends. \(onScreen(app))")
        keep(app, "blocked-lifted-\(look)")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Privacy"].waitForExistence(timeout: patience), "Back did not come to Privacy. \(onScreen(app))")

        // Their post is back in the feed.
        switchTab(app, "Feed")
        // The feed reads again; the post is the last card, so it is looked
        // for downwards until the read has come, within the one patience.
        XCTAssertTrue(atFeed(app), "Home did not open. \(onScreen(app))")
        let back = find(app, "like.p3")
        let until = Date().addingTimeInterval(patience)
        while !(back.exists && back.isHittable) && Date() < until {
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(back.exists && back.isHittable, "A person unblocked has no post in the feed again. \(onScreen(app))")

        // What the made-up server was asked: the list each time the page
        // opened, the block and the unblock once each.
        let shown = appInfo(app)
        let asked = served(shown)
        XCTAssertEqual(asked.filter { $0 == "list blocks" }.count, 2, "Blocked people was not read each time it opened: \(asked)")
        XCTAssertEqual(asked.filter { $0.hasPrefix("block ") }, ["block u-b"], "Not one PUT /blocks: \(asked)")
        XCTAssertEqual(asked.filter { $0.hasPrefix("unblock") }, ["unblock u-b"], "Not one DELETE /blocks: \(asked)")
        let trail = shown.components(separatedBy: "stand-in server:").first ?? shown
        for line in ["blocked: opened", "blocked: 0 listed", "blocked: 1 listed", "block: sent", "block: lifted"] {
            XCTAssertTrue(trail.contains(line), "App info did not keep \"\(line)\".")
        }
        for word in ["Tester", "tester", "u-b"] {
            XCTAssertFalse(trail.contains(word), "The trail holds \"\(word)\".")
        }
        app.terminate()
    }

    /// From Profile, Privacy in its settings, then Blocked people.
    private func openBlocked(_ app: XCUIApplication) {
        openProfile(app)
        // The List draws a row only near the screen, and Privacy sits
        // below the fold: Friends, above it, says Profile is drawn, and the
        // row is scrolled to before it is looked for.
        XCTAssertTrue(find(app, "row.friends").waitForExistence(timeout: patience), "Profile has no Friends counter. \(onScreen(app))")
        let privacy = find(app, "row.privacy")
        reveal(privacy, in: app)
        tapUntil(privacy, in: app, shows: app.navigationBars["Privacy"])
        XCTAssertTrue(app.navigationBars["Privacy"].waitForExistence(timeout: patience), "Privacy did not open. \(onScreen(app))")
        let row = find(app, "row.blocked")
        XCTAssertTrue(row.waitForExistence(timeout: patience), "Privacy has no Blocked people. \(onScreen(app))")
        row.tap()
        XCTAssertTrue(app.navigationBars["Blocked people"].waitForExistence(timeout: patience), "Blocked people did not open. \(onScreen(app))")
    }

    /// "I fed this cat": on Mitzi's page, the sheet with the spots of her
    /// place first, one chosen, a second tap taking it back and a third
    /// choosing it again; logged, and the card says "Last fed just now"
    /// and thanks. On Shachor's, whom the member fed a short while ago:
    /// refused, said in the sheet, which stays, and the card unchanged.
    /// What the made-up server was asked, and the trail. Then a launch
    /// with the `feeding` flag off: no card at all.
    private func feeding(look: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-look", look]
        app.launch()
        openCats(app)
        let mitzi = find(app, "gallery.c1")
        XCTAssertTrue(mitzi.waitForExistence(timeout: patience), "The gallery did not show its cats. \(onScreen(app))")
        mitzi.tap()
        let log = app.buttons["cat.fed.log"].firstMatch
        XCTAssertTrue(log.waitForExistence(timeout: patience), "Mitzi's page has no \"I fed this cat\". \(onScreen(app))")
        XCTAssertEqual(log.label, "I fed this cat")
        reveal(log, in: app)
        log.tap()

        // The sheet: the question, the lead, "Where?" with the library's
        // spot first (she is usually near the library), nothing chosen.
        let sheet = app.navigationBars["You fed Mitzi?"]
        XCTAssertTrue(sheet.waitForExistence(timeout: patience), "\"I fed this cat\" did not open the sheet. \(onScreen(app))")
        expect(app, "feeding.lead", "Log food or water you left out, so everyone can see when this cat last ate.")
        XCTAssertTrue(find(app, "feeding.where").exists, "The sheet has no \"Where?\". \(onScreen(app))")
        let steps = app.buttons["feeding.spot.library-steps"].firstMatch
        let yard = app.buttons["feeding.spot.union-yard"].firstMatch
        let gate = app.buttons["feeding.spot.dorms-gate"].firstMatch
        XCTAssertTrue(steps.waitForExistence(timeout: patience) && yard.exists && gate.exists, "The sheet does not list the three spots. \(onScreen(app))")
        XCTAssertLessThan(steps.frame.minY, yard.frame.minY, "The spot of her own place is not first.")
        XCTAssertLessThan(yard.frame.minY, gate.frame.minY, "The other spots are not in the file's order.")
        for spot in [steps, yard, gate] {
            XCTAssertEqual(spot.value as? String, "not chosen", "\(spot.identifier) is chosen before any tap.")
        }
        // At most one: a tap chooses, another spot moves the choice, a
        // second tap on it takes it back.
        yard.tap()
        XCTAssertEqual(yard.value as? String, "chosen", "A spot tapped is not chosen.")
        steps.tap()
        XCTAssertEqual(steps.value as? String, "chosen")
        XCTAssertEqual(yard.value as? String, "not chosen", "Two spots are chosen at once.")
        steps.tap()
        XCTAssertEqual(steps.value as? String, "not chosen", "A second tap did not take the choice back.")
        steps.tap()
        XCTAssertEqual(steps.value as? String, "chosen")
        keep(app, "feeding-\(look)")

        // Logged: the sheet closes, the card says just now, and thanks.
        app.buttons["feeding.send"].firstMatch.tap()
        XCTAssertTrue(gone(sheet), "The sheet stayed after the feeding was logged. \(onScreen(app))")
        expect(app, "cat.fed.last", "Last fed just now")
        let thanks = find(app, "cat.fed.thanks")
        XCTAssertTrue(thanks.waitForExistence(timeout: patience), "The page does not thank the member. \(onScreen(app))")
        XCTAssertEqual(thanks.label, "Thanks! Mitzi's feeding is logged.")
        reveal(thanks, in: app)
        keep(app, "cat-fed-\(look)")

        // Shachor, fed by the member a short while ago: refused.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let shachor = find(app, "gallery.c2")
        XCTAssertTrue(shachor.waitForExistence(timeout: patience), "Back did not come to the gallery. \(onScreen(app))")
        reveal(shachor, in: app)
        shachor.tap()
        let again = app.buttons["cat.fed.log"].firstMatch
        XCTAssertTrue(again.waitForExistence(timeout: patience), "Shachor's page has no \"I fed this cat\". \(onScreen(app))")
        let before = find(app, "cat.fed.last").label
        reveal(again, in: app)
        again.tap()
        let his = app.navigationBars["You fed Shachor?"]
        XCTAssertTrue(his.waitForExistence(timeout: patience), "The sheet did not open on Shachor's page. \(onScreen(app))")
        app.buttons["feeding.send"].firstMatch.tap()
        expect(app, "feeding.said", "You logged a feeding for this cat a short while ago.")
        XCTAssertTrue(his.exists, "The sheet closed on a refusal. \(onScreen(app))")
        keep(app, "feeding-too-soon-\(look)")
        app.buttons["feeding.cancel"].firstMatch.tap()
        XCTAssertTrue(gone(his), "Cancel did not close the sheet. \(onScreen(app))")
        XCTAssertEqual(find(app, "cat.fed.last").label, before, "A refused feeding changed the card.")
        XCTAssertFalse(find(app, "cat.fed.thanks").exists, "A refused feeding was thanked for. \(onScreen(app))")

        // What the made-up server was asked, and what the trail kept:
        // never who, which cat or which spot.
        let shown = appInfo(app)
        XCTAssertEqual(served(shown).filter { $0.hasPrefix("feeding") }, ["feeding c1 at library-steps", "feeding c2"], "Not one feeding each, with the spot chosen: \(served(shown))")
        let trail = shown.components(separatedBy: "stand-in server:").first ?? shown
        for line in ["feeding: logged", "feeding: refused (too_soon)"] {
            XCTAssertTrue(trail.contains(line), "App info did not keep \"\(line)\".")
        }
        for word in ["Mitzi", "Shachor", "Library steps", "library-steps"] {
            XCTAssertFalse(trail.contains(word), "The trail holds \"\(word)\".")
        }
        app.terminate()

        // The `feeding` flag off: a cat's page has no card at all.
        let off = XCUIApplication()
        off.launchArguments = ["-uiTesting", "-look", look, "-feedingOff"]
        off.launch()
        openCats(off)
        let offCat = find(off, "gallery.c1")
        XCTAssertTrue(offCat.waitForExistence(timeout: patience), "The gallery did not show its cats. \(onScreen(off))")
        offCat.tap()
        XCTAssertTrue(find(off, "cat.name").waitForExistence(timeout: patience), "Mitzi's page did not open. \(onScreen(off))")
        for part in ["cat.fed", "cat.fed.log", "cat.fed.last"] {
            XCTAssertFalse(find(off, part).exists, "With the feeding flag off, the page shows \(part). \(onScreen(off))")
        }
        XCTAssertFalse(off.buttons["I fed this cat"].exists, "With the feeding flag off, the page has \"I fed this cat\". \(onScreen(off))")
        off.terminate()
    }

    /// The map, a launch of its own (#188; the v4 design, §9a, #231),
    /// opened from Mitzi's page, the only way to it. Every assertion is on
    /// what the app draws over the map (the markers, the bar, the card),
    /// never on the map's tiles: a simulator on a runner may draw them
    /// blank. Mitzi chosen: her name on the filter pill, her card with
    /// when she was last seen, the locate-me circle, and the quiet line
    /// about the stand-in places; the cat with no place has no marker.
    /// Shachor's marker swaps the card; ✕ shows every cat and no card;
    /// Mitzi's marker again, and her card opens her page, with no map
    /// circle (the map is in the stack already). Locate-me is not tapped:
    /// the system's own question would stay over the walk. And the trail,
    /// which says the map opened and a cat was chosen, never which.
    private func mapLaunch(look: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-look", look]
        app.launch()
        openCats(app)
        let tile = find(app, "gallery.c1")
        XCTAssertTrue(tile.waitForExistence(timeout: patience), "The gallery did not show its cats. \(onScreen(app))")
        tile.tap()
        let show = app.buttons["cat.map"].firstMatch
        XCTAssertTrue(show.waitForExistence(timeout: patience), "Mitzi's page has no map circle. \(onScreen(app))")
        show.tap()

        // Mitzi chosen: the pill, the card, the markers, locate-me.
        let locate = app.buttons["map.locate"].firstMatch
        XCTAssertTrue(locate.waitForExistence(timeout: patience), "The map did not open. \(onScreen(app))")
        XCTAssertEqual(locate.label, "Show where I am")
        expect(app, "map.filter", "Mitzi")
        let card = find(app, "map.card")
        XCTAssertTrue(card.waitForExistence(timeout: patience), "The map has no card for Mitzi. \(onScreen(app))")
        XCTAssertTrue(card.label.hasPrefix("Mitzi, Seen "), "Mitzi's card says \(card.label).")
        expect(app, "map.placeholder", "These places are stand-ins until the real ones are set.")
        let mitzi = find(app, "map.cat.c1")
        let shachor = find(app, "map.cat.c2")
        XCTAssertTrue(mitzi.waitForExistence(timeout: patience) && shachor.exists, "The map has no marker for each cat with a place. \(onScreen(app))")
        XCTAssertFalse(find(app, "map.cat.c3").exists, "The cat with no place has a marker. \(onScreen(app))")
        // No place names on the map (§1).
        for place in ["Aranne Library", "Building 96 · Engineering", "Student Union"] {
            XCTAssertFalse(app.staticTexts[place].exists, "The map names \(place). \(onScreen(app))")
        }
        keep(app, "map-\(look)")

        // Another marker swaps the card.
        shachor.tap()
        expect(app, "map.filter", "Shachor")
        let swapped = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH %@", "Shachor, Seen "), object: card)
        XCTAssertEqual(XCTWaiter().wait(for: [swapped], timeout: patience), .completed, "Shachor's marker did not swap the card. \(onScreen(app))")
        keep(app, "map-other-\(look)")

        // ✕: every cat alike, and no card.
        app.buttons["map.filter.clear"].firstMatch.tap()
        XCTAssertTrue(gone(card), "The card stayed with every cat shown. \(onScreen(app))")
        XCTAssertFalse(find(app, "map.filter").exists, "The filter pill stayed with every cat shown. \(onScreen(app))")
        XCTAssertTrue(mitzi.exists && shachor.exists, "Every cat shown lost a marker. \(onScreen(app))")
        keep(app, "map-every-cat-\(look)")

        // Mitzi again, and her card opens her page, with no map circle.
        mitzi.tap()
        expect(app, "map.filter", "Mitzi")
        XCTAssertTrue(card.waitForExistence(timeout: patience), "Mitzi's marker brought no card. \(onScreen(app))")
        card.tap()
        expect(app, "cat.name", "Mitzi")
        XCTAssertFalse(app.buttons["cat.map"].firstMatch.exists, "A cat's page opened from the map offers the map again. \(onScreen(app))")

        // Back to the map, to her page, to the gallery.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(locate.waitForExistence(timeout: patience), "Back from Mitzi did not come to the map. \(onScreen(app))")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(show.waitForExistence(timeout: patience), "Back from the map did not come to Mitzi's page. \(onScreen(app))")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(find(app, "cats.search").waitForExistence(timeout: patience), "Back from Mitzi's page did not come to the gallery. \(onScreen(app))")

        // The trail: that the map opened and a cat was chosen; no cat,
        // no place.
        let shown = appInfo(app)
        let trail = shown.components(separatedBy: "stand-in server:").first ?? shown
        for line in ["map: opened", "map: a cat", "map: every cat", "map: opened a cat"] {
            XCTAssertTrue(trail.contains(line), "App info did not keep \"\(line)\".")
        }
        XCTAssertFalse(trail.contains("map: located"), "The trail says the phone was located with no tap.")
        for word in ["Mitzi", "Shachor", "Aranne", "Student Union", "library", "engineering"] {
            XCTAssertFalse(trail.contains(word), "The trail holds \"\(word)\".")
        }
        app.terminate()
    }

    // My proposals follows, launches of its own, beside the scan that
    // proposes a new cat (#180; out of the account's test, which neared
    // its ten minutes on a slow Mac).
    func testScanInLight() {
        scan(look: "light")
        myProposalsLaunch(look: "light")
    }

    func testScanInDark() {
        scan(look: "dark")
        myProposalsLaunch(look: "dark")
    }

    // Cases (#201): a pair of its own, cut by launch: a case sent from an
    // encounter and found in My cases; the form with no number set and My
    // cases with none; the member outside the circle, who sees nothing;
    // and a case on its own, with an overdue one (#221).
    func testCasesInLight() {
        cases(look: "light")
    }

    func testCasesInDark() {
        cases(look: "dark")
    }

    private func cases(look: String) {
        caseSent(look: look)
        caseNotReady(look: look)
        casesOff(look: look)
        // #221: a launch after these, not a pair of its own (the step
        // holds eighteen tests, seventeen already).
        caseAlone(look: look)
        // #230: Feed's search and its Help needed, the same way.
        helpNeeded(look: look)
    }

    /// One photo sent and posted as Mitzi; the encounter's line, the form
    /// with the number to call and the cat its pick named, a case sent
    /// (the terms are accepted), its page; then My cases, the new case
    /// first and one made-up case in each status, and the closed one's
    /// page. What App info kept and the stand-in was asked last.
    private func caseSent(look: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-look", look]
        app.launch()
        scanOne(app)
        let line = find(app, "scan.case")
        XCTAssertTrue(line.waitForExistence(timeout: patience), "The cat met has no line for a cat that looks hurt. \(onScreen(app))")
        XCTAssertEqual(line.label, "Does this cat look hurt or sick?")
        XCTAssertEqual(app.alerts.count, 0, "The line came with an alert.")
        reveal(line, in: app)
        keep(app, "met-case-line-\(look)")

        // The form: not an emergency service, the number and who answers,
        // the photo chosen, the cat the pick named, nothing to send yet.
        line.tap()
        let call = find(app, "case.call")
        XCTAssertTrue(call.waitForExistence(timeout: patience), "The case form has no number to call. \(onScreen(app))")
        XCTAssertTrue(call.label.contains("Call 050-000-0000"), "The form does not say the number: \(call.label)")
        XCTAssertTrue(call.label.contains("The made-up campus cat line"), "The form does not say who answers: \(call.label)")
        XCTAssertTrue(find(app, "case.not-emergency").label.hasPrefix("This is not an emergency service."), "The form does not say it is not an emergency service. \(onScreen(app))")
        XCTAssertEqual(find(app, "case.photo.1").value as? String, "chosen", "The encounter's photo is not chosen to begin with.")
        let send = app.buttons["case.send"].firstMatch
        XCTAssertTrue(send.exists, "The form has no Send. \(onScreen(app))")
        XCTAssertFalse(send.isEnabled, "Send can be tapped with nothing said of the cat.")
        // The phone knows where it is: the form says its exact place goes.
        expect(app, "case.place-line", "Your exact location is sent with this case, for the people who come to help. It is rounded when the case is closed.")
        keep(app, "case-form-\(look)")

        // What is wrong, how urgent, whether the member can stay.
        let hurt = find(app, "case.kind.hurt")
        reveal(hurt, in: app)
        hurt.tap()
        let chosen = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "chosen"), object: hurt)
        XCTAssertEqual(XCTWaiter().wait(for: [chosen], timeout: patience), .completed, "Tapping a kind did not choose it. \(onScreen(app))")
        let now = find(app, "case.urgency.now")
        reveal(now, in: app)
        now.tap()
        let stay = find(app, "case.stay.stay")
        reveal(stay, in: app)
        stay.tap()
        let named = find(app, "case.cat")
        reveal(named, in: app)
        XCTAssertEqual(named.label, "Mitzi", "The form does not name the cat the pick named.")
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: send)
        XCTAssertEqual(XCTWaiter().wait(for: [ready], timeout: patience), .completed, "Send cannot be tapped with every answer given. \(onScreen(app))")
        send.tap()

        // Its page: sent, and never that help is coming.
        expect(app, "case.not-looked", "Sent. A person has not looked yet.")
        XCTAssertEqual(find(app, "case.step.sent").value as? String, "reached", "The page does not mark Sent.")
        for step in ["seen", "going", "closed"] {
            XCTAssertEqual(find(app, "case.step.\(step)").value as? String, "not reached", "The page marks \(step) on a case just sent.")
        }
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", "help is coming")).firstMatch.exists, "The page promises help. \(onScreen(app))")
        keep(app, "case-sent-\(look)")
        app.buttons["case.close"].firstMatch.tap()
        XCTAssertTrue(gone(find(app, "case.not-looked")), "Done did not close the case. \(onScreen(app))")
        // Back on the cat met, which "Done" ends.
        let done = app.buttons["met.done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: patience), "Closing the case did not come back to the cat met. \(onScreen(app))")
        done.tap()
        XCTAssertTrue(gone(done), "Done did not end Scan. \(onScreen(app))")

        // My cases: the new one first, then one in each status.
        openMyCases(app)
        let fresh = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Hurt or bleeding")).firstMatch
        XCTAssertTrue(fresh.waitForExistence(timeout: patience), "My cases does not list the case just sent. \(onScreen(app))")
        XCTAssertTrue(fresh.label.contains("Sent"), "The case just sent does not say where it is: \(fresh.label)")
        let sent = find(app, "case.01JC0000000000000000000CA4")
        let seen = find(app, "case.01JC0000000000000000000CA3")
        let going = find(app, "case.01JC0000000000000000000CA2")
        let closed = find(app, "case.01JC0000000000000000000CA1")
        let unknown = find(app, "case.01JC0000000000000000000CA0")
        for (part, says) in [
            (sent, ["Eyes or nose", "Opened ", "Sent"]),
            (seen, ["Limping, Very thin", "Seen by a person"]),
            (going, ["Not moving", "Someone is going"]),
            (closed, ["A kitten alone", "Closed"]),
        ] {
            XCTAssertTrue(part.waitForExistence(timeout: patience), "My cases does not list \(part). \(onScreen(app))")
            for words in says {
                XCTAssertTrue(part.label.contains(words), "\(part.identifier) does not say \"\(words)\": \(part.label)")
            }
        }
        XCTAssertTrue(fresh.frame.minY < sent.frame.minY, "The case just sent is not first. \(onScreen(app))")
        keep(app, "my-cases-\(look)")
        reveal(unknown, in: app)
        XCTAssertEqual(unknown.label, "A case", "A case with a status this app does not know says more than it knows: \(unknown.label)")
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "paused")).firstMatch.exists, "A status's raw word is on screen. \(onScreen(app))")

        // The closed one: every step marked, how it ended, its cat.
        reveal(closed, in: app)
        closed.tap()
        expect(app, "case.outcome", "Taken to a vet")
        for step in ["sent", "seen", "going", "closed"] {
            XCTAssertEqual(find(app, "case.step.\(step)").value as? String, "reached", "The closed case does not mark \(step).")
        }
        XCTAssertFalse(find(app, "case.not-looked").exists, "A closed case says nobody has looked. \(onScreen(app))")
        keep(app, "case-closed-\(look)")
        let cat = find(app, "case.cat")
        reveal(cat, in: app)
        cat.tap()
        let catName = find(app, "cat.name")
        XCTAssertTrue(catName.waitForExistence(timeout: patience), "The case's cat did not open its page. \(onScreen(app))")
        XCTAssertEqual(catName.label, "Mitzi")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        // Back lands where the page was left, at its cat: How it ended is
        // scrolled off above it since the messages came below (#209), and
        // a list draws no row it has scrolled past.
        XCTAssertTrue(find(app, "case.cat").waitForExistence(timeout: patience), "Back did not come to the case. \(onScreen(app))")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["My cases"].waitForExistence(timeout: patience), "Back did not come to My cases. \(onScreen(app))")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: patience), "Back did not come to Profile. \(onScreen(app))")
        // In the circle, not a responder: no "Cases to look at" (#209).
        XCTAssertTrue(find(app, "row.my-cases").exists, "Profile is not where My cases is. \(onScreen(app))")
        XCTAssertFalse(find(app, "row.responder-cases").exists, "A member who is not a responder has Cases to look at. \(onScreen(app))")

        let shown = appInfo(app)
        let asks = served(shown)
        let trail = shown.components(separatedBy: "stand-in server:").first ?? shown
        XCTAssertTrue(asks.contains("case 1 kinds hurt urgency now stay stay cat c1 photos 1 no-note"), "The case did not go as the server takes it: \(asks)")
        XCTAssertTrue(asks.contains("case 1 place"), "The case went without the phone's place: \(asks)")
        for line in ["case: place sent", "case: form opened", "case: queued", "upload: a case queued", "upload: case 200", "case: sent", "my cases: opened", "my cases: 6 listed"] {
            XCTAssertTrue(trail.contains(line), "App info did not keep \"\(line)\".")
        }
        for word in ["hurt", "Hurt", "Mitzi", "050-000-0000", "campus cat line", "01JC", "31.26", "34.80"] {
            XCTAssertFalse(trail.contains(word), "The trail holds \"\(word)\".")
        }
        app.terminate()
    }

    /// "-casesNotReady -noCases": no number to call is set, so the form
    /// says cases cannot be opened and offers nothing to send; and My
    /// cases says the member has opened none.
    private func caseNotReady(look: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-look", look, "-casesNotReady", "-noCases"]
        app.launch()
        scanOne(app)
        let line = find(app, "scan.case")
        XCTAssertTrue(line.waitForExistence(timeout: patience), "The cat met has no line for a cat that looks hurt. \(onScreen(app))")
        reveal(line, in: app)
        line.tap()
        expect(app, "case.not-ready", "Cases cannot be opened right now.")
        XCTAssertFalse(app.buttons["case.send"].firstMatch.exists, "A form that cannot be sent offers Send. \(onScreen(app))")
        XCTAssertFalse(find(app, "case.call").exists, "A form with no number offers one. \(onScreen(app))")
        keep(app, "case-form-not-ready-\(look)")
        app.buttons["case.close"].firstMatch.tap()
        XCTAssertTrue(gone(find(app, "case.not-ready")), "Cancel did not close the form. \(onScreen(app))")
        openMyCases(app)
        expect(app, "my-cases.none", "You have not opened a case.")
        keep(app, "my-cases-none-\(look)")
        app.terminate()
    }

    /// "-casesOff": the member is not in the small circle. The end of Scan
    /// a cat has no line, and Profile no My cases: the app is what it was.
    private func casesOff(look: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-look", look, "-casesOff"]
        app.launch()
        openScan(app)
        XCTAssertTrue(find(app, "scan.take").waitForExistence(timeout: patience), "Scan a cat did not open. \(onScreen(app))")
        XCTAssertFalse(find(app, "scan.case-start").exists, "A member outside the circle is offered \"A cat needs help\". \(onScreen(app))")
        scanOne(app)
        XCTAssertTrue(find(app, "met.done").exists, "Scan a cat did not reach the cat met. \(onScreen(app))")
        XCTAssertFalse(find(app, "scan.case").exists, "A member outside the circle is offered a case. \(onScreen(app))")
        openProfile(app)
        // My cases would be just under My proposals: scrolled to, it is drawn.
        reveal(find(app, "row.my-proposals"), in: app)
        XCTAssertFalse(find(app, "row.my-cases").exists, "A member outside the circle has My cases. \(onScreen(app))")
        XCTAssertFalse(find(app, "row.responder-cases").exists, "A member who is not a responder has Cases to look at. \(onScreen(app))")
        let trail = appInfo(app)
        XCTAssertFalse(trail.contains("case info") || trail.contains("my cases"), "A member outside the circle reached a cases route.")
        app.terminate()
    }

    /// "-responder" off: Scan a cat's first page has "A cat needs help";
    /// its photo goes straight to the case form, never to "Which cat?";
    /// the case is sent with the phone's place and found in My cases; and
    /// CA4, sent three hours ago with nobody moving it, says so plainly
    /// above everything, with the number to call. No pick, no proposal, no
    /// post was asked for.
    private func caseAlone(look: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-look", look]
        app.launch()
        openScan(app)
        let start = find(app, "scan.case-start")
        XCTAssertTrue(start.waitForExistence(timeout: patience), "Scan a cat has no \"A cat needs help\". \(onScreen(app))")
        XCTAssertEqual(start.label, "A cat needs help")
        XCTAssertTrue(find(app, "scan.take").exists, "Scan a cat lost its own way in. \(onScreen(app))")
        keep(app, "camera-with-case-entry-\(look)")

        // The same camera; the photo, then "Next", then the form.
        start.tap()
        XCTAssertTrue(gone(start), "\"A cat needs help\" stayed once tapped. \(onScreen(app))")
        find(app, "scan.take").tap()
        expect(app, "scan.count", "1 photo")
        XCTAssertTrue(find(app, "scan.case-hint").exists, "The photos do not say they are a case's. \(onScreen(app))")
        XCTAssertFalse(find(app, "scan.gallery").exists, "A case's photos can come from the gallery. \(onScreen(app))")
        let next = app.buttons["scan.send"].firstMatch
        XCTAssertEqual(next.label, "Next")
        next.tap()
        let call = find(app, "case.call")
        XCTAssertTrue(call.waitForExistence(timeout: patience), "Next did not open the case form. \(onScreen(app))")
        expect(app, "case.place-line", "Your exact location is sent with this case, for the people who come to help. It is rounded when the case is closed.")
        XCTAssertEqual(find(app, "case.photo.1").value as? String, "chosen", "The photo is not chosen to begin with.")
        XCTAssertFalse(find(app, "case.cat").exists, "A case on its own names a cat nobody chose. \(onScreen(app))")
        keep(app, "case-form-alone-\(look)")
        for id in ["case.kind.limping", "case.urgency.today", "case.stay.back"] {
            let row = find(app, id)
            reveal(row, in: app)
            row.tap()
        }
        let send = app.buttons["case.send"].firstMatch
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: send)
        XCTAssertEqual(XCTWaiter().wait(for: [ready], timeout: patience), .completed, "Send cannot be tapped with every answer given. \(onScreen(app))")
        send.tap()
        expect(app, "case.not-looked", "Sent. A person has not looked yet.")
        app.buttons["case.close"].firstMatch.tap()
        // Done ends Scan: the tabs are back, and "Which cat is it?" was
        // never asked.
        XCTAssertTrue(gone(find(app, "case.not-looked")), "Done did not close the case. \(onScreen(app))")
        XCTAssertTrue(app.tabBars.buttons["Feed"].waitForExistence(timeout: patience), "Done did not end Scan. \(onScreen(app))")
        XCTAssertFalse(app.staticTexts["Which cat is it?"].exists, "A case on its own asked which cat. \(onScreen(app))")

        // My cases: the case first; CA4 overdue, said above everything.
        openMyCases(app)
        let fresh = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Limping, Opened")).firstMatch
        XCTAssertTrue(fresh.waitForExistence(timeout: patience), "My cases does not list the case opened on its own. \(onScreen(app))")
        expect(app, "case.overdue", "No one has looked at this case yet.")
        XCTAssertTrue(find(app, "case.call").exists, "My cases says nobody has looked without the number to call. \(onScreen(app))")
        let late = find(app, "case.01JC0000000000000000000CA4")
        reveal(late, in: app)
        XCTAssertTrue(late.label.contains("No one has looked at this case yet."), "CA4's row does not say nobody has looked: \(late.label)")
        XCTAssertFalse(fresh.label.contains("No one has looked"), "A case just sent is said to be overdue: \(fresh.label)")
        late.tap()
        expect(app, "case.overdue", "No one has looked at this case yet.")
        let number = find(app, "case.call")
        XCTAssertTrue(number.waitForExistence(timeout: patience), "The overdue page has no number to call. \(onScreen(app))")
        XCTAssertTrue(number.label.contains("Call 050-000-0000") && number.label.contains("The made-up campus cat line"), "The overdue page does not say the number and who answers: \(number.label)")
        XCTAssertTrue(find(app, "case.overdue").frame.minY < find(app, "case.step.sent").frame.minY, "Nobody having looked is not above everything. \(onScreen(app))")
        XCTAssertFalse(find(app, "case.not-looked").exists, "The overdue page also says the quiet line. \(onScreen(app))")
        XCTAssertFalse(find(app, "case.place.map").exists || find(app, "case.place.none").exists, "The reporter's page shows a place. \(onScreen(app))")
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", "help is coming")).firstMatch.exists, "The page promises help. \(onScreen(app))")
        keep(app, "case-overdue-\(look)")

        let shown = appInfo(app)
        let asks = served(shown)
        let trail = shown.components(separatedBy: "stand-in server:").first ?? shown
        XCTAssertTrue(asks.contains("case 1 kinds limping urgency today stay back cat none photos 1 no-note"), "The case did not go as the server takes it: \(asks)")
        XCTAssertTrue(asks.contains("case 1 place"), "The case went without the phone's place: \(asks)")
        XCTAssertFalse(asks.contains { $0.hasPrefix("pick") || $0.hasPrefix("proposal") || $0.hasPrefix("post") }, "A case on its own made a pick, a proposal or a post: \(asks)")
        for line in ["case: started on its own", "case: place sent", "upload: case 200"] {
            XCTAssertTrue(trail.contains(line), "App info did not keep \"\(line)\".")
        }
        for word in ["31.26", "34.80", "Limping", "limping", "01JC"] {
            XCTAssertFalse(trail.contains(word), "The trail holds \"\(word)\".")
        }
        app.terminate()
    }

    /// "-responder": CB3's page, open, with its exact place on a map, the
    /// accuracy, and "Open in Maps" (not tapped: it leaves the app); CB1,
    /// closed, with its rounded place said to be approximate. Words only,
    /// never the map's tiles.
    private func casePlaces(look: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-look", look, "-responder"]
        app.launch()
        openResponderCases(app)
        let cb3 = find(app, "case.01JC0000000000000000000CB3")
        XCTAssertTrue(cb3.waitForExistence(timeout: patience), "Cases to look at does not list CB3. \(onScreen(app))")
        cb3.tap()
        let map = find(app, "case.place.map")
        XCTAssertTrue(map.waitForExistence(timeout: patience), "A case with a place shows no map. \(onScreen(app))")
        XCTAssertEqual(map.label, "Where the cat is")
        expect(app, "case.place.accuracy", "Within about 9 m")
        let open = find(app, "case.place.open")
        reveal(open, in: app)
        XCTAssertEqual(open.label, "Open in Maps")
        XCTAssertFalse(find(app, "case.place.approximate").exists, "An open case's exact place is said to be approximate. \(onScreen(app))")
        reveal(map, in: app)
        keep(app, "case-responder-place-\(look)")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let closedLink = find(app, "cases.closed")
        reveal(closedLink, in: app)
        closedLink.tap()
        let cb1 = find(app, "case.01JC0000000000000000000CB1")
        XCTAssertTrue(cb1.waitForExistence(timeout: patience), "Closed does not list CB1. \(onScreen(app))")
        cb1.tap()
        let approximate = find(app, "case.place.approximate")
        XCTAssertTrue(approximate.waitForExistence(timeout: patience), "A closed case's place is not said to be approximate. \(onScreen(app))")
        XCTAssertEqual(approximate.label, "Approximate: rounded to about 100 m when the case was closed.")
        XCTAssertFalse(find(app, "case.place.accuracy").exists, "A closed case's place has an accuracy. \(onScreen(app))")
        reveal(find(app, "case.place.map"), in: app)
        keep(app, "case-closed-place-\(look)")
        let trail = appInfo(app)
        for word in ["31.26", "34.80", "bike racks"] {
            XCTAssertFalse(trail.contains(word), "The trail holds \"\(word)\".")
        }
        app.terminate()
    }

    /// Feed's v4 top bar and its two tabs (#230), a launch of its own: the
    /// search leaves the cards it matches; scrolling down folds the row to
    /// a magnifier beside "+", and back at the top it opens; a post's cat
    /// opens its page. Help needed, with its red dot, holds the member's
    /// open cases, newest first, as emergency cards with no "I can help"
    /// (not a responder) and no place; a card opens its case. "+" there is
    /// a menu: "Report emergency" opens Scan in its case mode, "Report
    /// missing" a page of its own.
    private func helpNeeded(look: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-look", look]
        app.launch()
        XCTAssertTrue(atFeed(app), "The app did not open on Feed. \(onScreen(app))")
        let first = find(app, "like.p1")
        XCTAssertTrue(first.waitForExistence(timeout: patience), "The feed did not show its first post. \(onScreen(app))")
        let switcher = find(app, "feed.switch")
        XCTAssertTrue(switcher.exists, "Feed has no Feed and Help needed. \(onScreen(app))")
        XCTAssertTrue(find(app, "feed.tab.feed").isSelected, "Feed is not the tab chosen first. \(onScreen(app))")

        // The search: Shachor's vote card stays, Mitzi's post goes.
        let search = find(app, "feed.search")
        search.tap()
        search.typeText("Shachor\n")
        XCTAssertTrue(gone(first), "A post the search does not match is still there. \(onScreen(app))")
        XCTAssertTrue(find(app, "vote.foot.c2").waitForExistence(timeout: patience), "The card the search matches is not there. \(onScreen(app))")
        keep(app, "home-search-\(look)")
        app.buttons["feed.search.clear"].firstMatch.tap()
        XCTAssertTrue(first.waitForExistence(timeout: patience), "Clearing the search did not bring the feed back. \(onScreen(app))")

        // Down the feed the row folds; at the top it opens again.
        reveal(find(app, "like.p3"), in: app)
        XCTAssertTrue(find(app, "feed.search.open").waitForExistence(timeout: patience), "Scrolling down did not fold the row. \(onScreen(app))")
        XCTAssertTrue(app.buttons["feed.new"].firstMatch.exists, "The folded row has no \"+\". \(onScreen(app))")
        keep(app, "home-folded-\(look)")
        for _ in 0..<8 where !search.exists {
            app.swipeDown(velocity: .fast)
        }
        XCTAssertTrue(search.waitForExistence(timeout: patience), "Back at the top the row did not open. \(onScreen(app))")

        // A post's cat opens its page on Feed's stack.
        let cat = find(app, "post.cat.p1")
        reveal(cat, in: app)
        let name = find(app, "cat.name")
        tapUntil(cat, in: app, shows: name)
        expect(app, "cat.name", "Mitzi")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(atFeed(app), "Back did not come to Feed. \(onScreen(app))")

        // Help needed, with its red dot: the member's open cases.
        let help = find(app, "feed.tab.help")
        expect(app, "feed.tab.help", "Help needed, cases open")
        help.tap()
        let card = { (tail: String) in self.find(app, "case.01JC0000000000000000000\(tail)") }
        XCTAssertTrue(card("CA4").waitForExistence(timeout: patience), "Help needed does not hold the newest open case. \(onScreen(app))")
        XCTAssertTrue(help.isSelected, "Help needed is not the tab chosen. \(onScreen(app))")
        expect(app, "case.title.01JC0000000000000000000CA4", "Cat with sore eyes")
        XCTAssertTrue(card("CA3").exists, "Help needed does not hold the second open case. \(onScreen(app))")
        XCTAssertLessThan(card("CA4").frame.minY, card("CA3").frame.minY, "The newest case is not first. \(onScreen(app))")
        expect(app, "case.cat.01JC0000000000000000000CA3", "Possibly Shachor")
        XCTAssertFalse(find(app, "case.help.01JC0000000000000000000CA4").exists, "A member who is not a responder is offered \"I can help\". \(onScreen(app))")
        XCTAssertFalse(find(app, "case.map.01JC0000000000000000000CA4").exists, "A member who is not a responder is offered the case's place. \(onScreen(app))")
        XCTAssertTrue(find(app, "case.share.01JC0000000000000000000CA4").exists, "An emergency card has no Share. \(onScreen(app))")
        keep(app, "home-help-\(look)")
        // The third, on its way; nothing closed, nothing of a status this
        // app does not know.
        reveal(find(app, "case.title.01JC0000000000000000000CA2"), in: app)
        expect(app, "case.going.01JC0000000000000000000CA2", "On the way")
        XCTAssertFalse(card("CA1").exists || card("CA0").exists, "Help needed holds a case that is not open. \(onScreen(app))")
        for _ in 0..<8 where !find(app, "feed.search").exists {
            app.swipeDown(velocity: .fast)
        }

        // A card opens its case: the reporter's page.
        let title = find(app, "case.title.01JC0000000000000000000CA4")
        reveal(title, in: app)
        let page = app.navigationBars["Your case"]
        tapUntil(title, in: app, shows: page)
        XCTAssertTrue(page.waitForExistence(timeout: patience), "A card did not open its case. \(onScreen(app))")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(atFeed(app), "Back did not come to Feed. \(onScreen(app))")
        XCTAssertTrue(card("CA4").waitForExistence(timeout: patience), "Back from the case did not come to Help needed. \(onScreen(app))")

        // "+" on Help needed: Report missing, a page not designed yet.
        let plus = app.buttons["feed.new"].firstMatch
        let missing = openMenu(plus, in: app, until: "Report missing")
        XCTAssertTrue(item(app, "Report emergency").exists, "The menu has no Report emergency. \(onScreen(app))")
        keep(app, "home-help-menu-\(look)")
        missing.tap()
        XCTAssertTrue(app.navigationBars["Report missing"].waitForExistence(timeout: patience), "Report missing did not open its page. \(onScreen(app))")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(atFeed(app), "Back did not come to Feed. \(onScreen(app))")

        // Report emergency: Scan, in its case mode from the start.
        openMenu(plus, in: app, until: "Report emergency").tap()
        XCTAssertTrue(find(app, "scan.take").waitForExistence(timeout: patience), "Report emergency did not open Scan. \(onScreen(app))")
        XCTAssertTrue(find(app, "scan.case-hint").exists, "Report emergency opened Scan outside its case mode. \(onScreen(app))")
        XCTAssertFalse(find(app, "scan.case-start").exists, "Scan in its case mode offers to start a case. \(onScreen(app))")
        app.buttons["scan.close"].firstMatch.tap()
        XCTAssertTrue(atFeed(app), "Closing Scan did not come back to Feed. \(onScreen(app))")

        let trail = appInfo(app)
        for line in ["help: 3 open", "feed: help needed", "feed: opened a cat", "help: opened a case", "feed: report missing", "feed: report emergency"] {
            XCTAssertTrue(trail.contains(line), "App info did not keep \"\(line)\".")
        }
        let told = trail.components(separatedBy: "stand-in server:").first ?? trail
        for word in ["Shachor", "Mitzi", "01JC", "sore eyes"] {
            XCTAssertFalse(told.contains(word), "The trail holds \"\(word)\".")
        }
        app.terminate()
    }

    /// "-responder": Help needed holds every open case, other people's
    /// too, each with "I can help", which opens the responder's page.
    private func helpForResponders(look: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-look", look, "-responder"]
        app.launch()
        XCTAssertTrue(atFeed(app), "The app did not open on Feed. \(onScreen(app))")
        let help = find(app, "feed.tab.help")
        expect(app, "feed.tab.help", "Help needed, cases open")
        help.tap()
        let mine = find(app, "case.help.01JC0000000000000000000CA4")
        XCTAssertTrue(mine.waitForExistence(timeout: patience), "A responder's card has no \"I can help\". \(onScreen(app))")
        XCTAssertEqual(mine.label, "I can help")
        keep(app, "home-help-responder-\(look)")
        // Someone else's open case is there too.
        let others = find(app, "case.title.01JC0000000000000000000CB2")
        reveal(others, in: app)
        for _ in 0..<8 where !find(app, "feed.search").exists {
            app.swipeDown(velocity: .fast)
        }
        reveal(mine, in: app)
        let page = app.navigationBars["Case"]
        tapUntil(mine, in: app, shows: page)
        XCTAssertTrue(page.waitForExistence(timeout: patience), "\"I can help\" did not open the responder's page. \(onScreen(app))")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(atFeed(app), "Back did not come to Feed. \(onScreen(app))")
        app.terminate()
    }

    // The responders' side of cases (#209): a pair of its own, cut by
    // launch: a case moved from sent to going to closed, someone else's
    // move first, the closed list and the reporter's page of the same
    // case; messages, sent as the reporter and read as a responder; no
    // open case; and where the cat is (#221).
    func testRespondersInLight() {
        responders(look: "light")
    }

    func testRespondersInDark() {
        responders(look: "dark")
    }

    private func responders(look: String) {
        responderMoves(look: look)
        responderMessages(look: look)
        respondersNone(look: look)
        // #221: where the cat is, open and closed.
        casePlaces(look: look)
        // #230: Help needed on Feed, as a responder sees it.
        helpForResponders(look: look)
    }

    /// "-responder": Cases to look at, most urgent first; CB2, whose
    /// reporter left, moved on by someone else first; CA4, the member's
    /// own, moved to going and closed as taken to a vet without being
    /// marked seen; then under Closed, a second page read through the
    /// cursor; and the reporter's page of CA4 with each step.
    private func responderMoves(look: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-look", look, "-responder"]
        app.launch()
        openResponderCases(app)
        let order = ["CA2", "CB3", "CB2", "CA3", "CA4"].map { find(app, "case.01JC0000000000000000000\($0)") }
        for row in order {
            XCTAssertTrue(row.waitForExistence(timeout: patience), "Cases to look at does not list \(row). \(onScreen(app))")
        }
        for (above, below) in zip(order, order.dropFirst()) {
            XCTAssertTrue(above.frame.minY < below.frame.minY, "\(above.identifier) is not above \(below.identifier). \(onScreen(app))")
        }
        for (row, says) in [
            (order[1], ["Hurt or bleeding", "Now", "Sent"]),
            (order[2], ["Eyes or nose, Very thin", "Today", "Seen by a person"]),
        ] {
            for words in says {
                XCTAssertTrue(row.label.contains(words), "\(row.identifier) does not say \"\(words)\": \(row.label)")
            }
        }
        // CA4 has waited three hours with nobody moving it: marked, and
        // still where the server put it. CB3, an hour old, is not.
        XCTAssertTrue(order[4].label.contains("Waiting over two hours"), "An overdue case is not marked: \(order[4].label)")
        XCTAssertFalse(order[1].label.contains("Waiting over two hours"), "A case an hour old is marked overdue: \(order[1].label)")
        XCTAssertFalse(find(app, "case.01JC0000000000000000000CA1").exists, "A closed case is in the open list. \(onScreen(app))")
        XCTAssertFalse(find(app, "case.01JC0000000000000000000CA0").exists, "A case of a status this app does not know is in the open list. \(onScreen(app))")
        keep(app, "cases-open-\(look)")

        // CB2: who reported it (gone), their false report, who saw it.
        order[2].tap()
        let reporter = find(app, "case.reporter")
        XCTAssertTrue(reporter.waitForExistence(timeout: patience), "A responder's page does not say who reported it. \(onScreen(app))")
        XCTAssertEqual(reporter.label, "Someone who left")
        expect(app, "case.false-reports", "1 earlier false report")
        XCTAssertTrue(find(app, "case.step.seen").label.contains("Second Tester"), "The page does not say who saw it: \(find(app, "case.step.seen").label)")
        XCTAssertFalse(find(app, "case.call").exists, "A responder's page offers the number to call. \(onScreen(app))")
        XCTAssertFalse(find(app, "case.move.seen").exists, "A case already seen offers \"I've seen it\". \(onScreen(app))")
        keep(app, "case-responder-\(look)")
        // CB2 was sent with no place: the page says so, and offers no map.
        let nowhere = find(app, "case.place.none")
        reveal(nowhere, in: app)
        XCTAssertEqual(nowhere.label, "No location was sent.")
        XCTAssertFalse(find(app, "case.place.open").exists, "A case with no place offers Maps. \(onScreen(app))")
        keep(app, "case-responder-no-place-\(look)")
        // Someone else moved it first: the page shows it as it is now.
        let going = find(app, "case.move.going")
        reveal(going, in: app)
        XCTAssertEqual(going.label, "I'm going")
        going.tap()
        expect(app, "case.notice", "Someone else updated this case.")
        XCTAssertEqual(find(app, "case.step.going").value as? String, "reached", "The page does not show the move someone else made. \(onScreen(app))")
        XCTAssertTrue(find(app, "case.step.going").label.contains("Third Tester"), "The page does not say who is going.")
        XCTAssertFalse(find(app, "case.move.going").exists, "\"I'm going\" is still offered on a case someone is going to. \(onScreen(app))")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // CA4: just sent. Opening it marks nothing.
        let ca4 = find(app, "case.01JC0000000000000000000CA4")
        XCTAssertTrue(ca4.waitForExistence(timeout: patience), "Back did not come to the list. \(onScreen(app))")
        reveal(ca4, in: app)
        ca4.tap()
        let reported = find(app, "case.reporter")
        XCTAssertTrue(reported.waitForExistence(timeout: patience), "CA4's page did not open. \(onScreen(app))")
        XCTAssertEqual(reported.label, "Test Member")
        XCTAssertFalse(find(app, "case.false-reports").exists, "A reporter with no false report is said to have some. \(onScreen(app))")
        for move in ["seen", "going", "close"] {
            XCTAssertTrue(find(app, "case.move.\(move)").exists, "A case just sent does not offer \(move). \(onScreen(app))")
        }
        XCTAssertEqual(find(app, "case.step.seen").value as? String, "not reached", "Opening the page marked it seen.")

        // I'm going, then Close… as taken to a vet.
        let goingNow = find(app, "case.move.going")
        reveal(goingNow, in: app)
        goingNow.tap()
        let reachedGoing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "reached"), object: find(app, "case.step.going"))
        XCTAssertEqual(XCTWaiter().wait(for: [reachedGoing], timeout: patience), .completed, "\"I'm going\" did not move the case. \(onScreen(app))")
        XCTAssertTrue(find(app, "case.step.going").label.contains("Test Member"), "The step does not say who is going.")
        XCTAssertFalse(find(app, "case.move.seen").exists, "A case someone is going to offers \"I've seen it\". \(onScreen(app))")
        XCTAssertFalse(find(app, "case.notice").exists, "The member's own move is said to be someone else's. \(onScreen(app))")
        keep(app, "case-going-\(look)")
        let close = find(app, "case.move.close")
        reveal(close, in: app)
        XCTAssertEqual(close.label, "Close…")
        close.tap()
        XCTAssertTrue(app.navigationBars["How did it end?"].waitForExistence(timeout: patience), "Close… did not ask how it ended. \(onScreen(app))")
        for (outcome, words) in [
            ("vet", "Taken to a vet"), ("treated", "Treated on the spot"), ("not_found", "The cat was not found"),
            ("cared_for", "Already being cared for"), ("not_needed", "No help was needed"), ("false_report", "A false report"),
        ] {
            expect(app, "case.outcome.\(outcome)", words)
        }
        keep(app, "case-close-ask-\(look)")
        // A false report asks once more; Cancel sends nothing.
        find(app, "case.outcome.false_report").tap()
        let asked = app.alerts["Close as a false report?"]
        XCTAssertTrue(asked.waitForExistence(timeout: patience), "A false report was not asked about. \(onScreen(app))")
        answer(asked, "Cancel")
        find(app, "case.outcome.vet").tap()
        expect(app, "case.outcome", "Taken to a vet")
        XCTAssertEqual(find(app, "case.step.closed").value as? String, "reached", "Closing did not close the case.")
        XCTAssertFalse(find(app, "case.move.close").exists, "A closed case offers Close… again. \(onScreen(app))")
        keep(app, "case-closed-responder-\(look)")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // The open list no longer has it; Closed does, newest first, and
        // the second page comes with the cursor.
        XCTAssertTrue(find(app, "cases.closed").waitForExistence(timeout: patience), "Back did not come to the list. \(onScreen(app))")
        XCTAssertTrue(gone(find(app, "case.01JC0000000000000000000CA4")), "A closed case stays in the open list. \(onScreen(app))")
        let closedLink = find(app, "cases.closed")
        reveal(closedLink, in: app)
        closedLink.tap()
        XCTAssertTrue(app.navigationBars["Closed"].waitForExistence(timeout: patience), "Closed did not open. \(onScreen(app))")
        let closedOrder = ["CA4", "CB1", "CA1"].map { find(app, "case.01JC0000000000000000000\($0)") }
        for row in closedOrder {
            XCTAssertTrue(row.waitForExistence(timeout: patience), "Closed does not list \(row). \(onScreen(app))")
        }
        XCTAssertTrue(closedOrder[0].label.contains("Taken to a vet"), "The case just closed does not say how it ended: \(closedOrder[0].label)")
        XCTAssertTrue(closedOrder[1].label.contains("Treated on the spot"), "CB1 does not say how it ended: \(closedOrder[1].label)")
        XCTAssertTrue(closedOrder[0].frame.minY < closedOrder[1].frame.minY, "The case just closed is not first. \(onScreen(app))")
        keep(app, "cases-closed-\(look)")

        // The reporter's page of the same case: each step.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Cases to look at"].waitForExistence(timeout: patience), "Back did not come to the list. \(onScreen(app))")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: patience), "Back did not come to Profile. \(onScreen(app))")
        openMyCases(app)
        let mine = find(app, "case.01JC0000000000000000000CA4")
        XCTAssertTrue(mine.waitForExistence(timeout: patience), "My cases does not list CA4. \(onScreen(app))")
        XCTAssertTrue(mine.label.contains("Closed"), "My cases does not say CA4 is closed: \(mine.label)")
        mine.tap()
        expect(app, "case.outcome", "Taken to a vet")
        for (step, state) in [("sent", "reached"), ("seen", "not reached"), ("going", "reached"), ("closed", "reached")] {
            XCTAssertEqual(find(app, "case.step.\(step)").value as? String, state, "The reporter's page has \(step) \(state == "reached" ? "not " : "")reached.")
        }
        XCTAssertFalse(find(app, "case.step.going").label.contains("Test Member"), "The reporter's page says who moved the case.")
        XCTAssertFalse(find(app, "case.reporter").exists || find(app, "case.move.close").exists, "The reporter's page is a responder's. \(onScreen(app))")

        let shown = appInfo(app)
        let asks = served(shown)
        let trail = shown.components(separatedBy: "stand-in server:").first ?? shown
        for line in ["open cases", "case status CB2 changed", "case status CA4 going", "case status CA4 closed vet", "closed cases 1", "closed cases 2"] {
            XCTAssertTrue(asks.contains(line), "The stand-in was not asked \"\(line)\": \(asks)")
        }
        XCTAssertFalse(asks.contains { $0.hasPrefix("case status CA4 seen") || $0.contains("false_report") }, "A move nobody chose was sent: \(asks)")
        // Lines the end of the walk writes too: the trail keeps eighty.
        for line in ["cases: list", "case: opened by a responder", "case: moved first by someone else", "case: moved", "cases: closed list", "cases: 1 more closed"] {
            XCTAssertTrue(trail.contains(line), "App info did not keep \"\(line)\".")
        }
        for word in ["Taken to a vet", "vet)", "Third Tester", "Second Tester", "Test Member", "01JC", "bike racks"] {
            XCTAssertFalse(trail.contains(word), "The trail holds \"\(word)\".")
        }
        app.terminate()
    }

    /// "-responder": the messages of CA3, the member's own case, from both
    /// sides; one sent as its reporter, found on a responder's page of it;
    /// and CA1, closed, with its message and no field.
    private func responderMessages(look: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-look", look, "-responder"]
        app.launch()
        openMyCases(app)
        let ca3 = find(app, "case.01JC0000000000000000000CA3")
        XCTAssertTrue(ca3.waitForExistence(timeout: patience), "My cases does not list CA3. \(onScreen(app))")
        ca3.tap()
        XCTAssertTrue(find(app, "case.step.sent").waitForExistence(timeout: patience), "CA3's page did not open. \(onScreen(app))")
        // The messages are last: a list draws no row it has not scrolled to.
        let field = find(app, "case.message.field")
        reveal(field, in: app)
        let theirs = find(app, "case.message.01JC00000000000000000000M1")
        let mineBefore = find(app, "case.message.01JC00000000000000000000M2")
        XCTAssertTrue(theirs.label.contains("Second Tester") && theirs.label.contains("Responder"), "A responder's message does not say who wrote it: \(theirs.label)")
        XCTAssertTrue(mineBefore.label.hasPrefix("You"), "The member's own message is not theirs: \(mineBefore.label)")
        XCTAssertEqual(mineBefore.value as? String, "mine")
        XCTAssertTrue(theirs.frame.minY < mineBefore.frame.minY, "The messages are not oldest first. \(onScreen(app))")
        let send = app.buttons["case.message.send"].firstMatch
        XCTAssertFalse(send.isEnabled, "Send can be tapped with nothing written.")
        field.tap()
        field.typeText("Still there at noon.")
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: send)
        XCTAssertEqual(XCTWaiter().wait(for: [ready], timeout: patience), .completed, "Send cannot be tapped with a message written. \(onScreen(app))")
        send.tap()
        let sent = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "case.message.", "Still there at noon.")).firstMatch
        XCTAssertTrue(sent.waitForExistence(timeout: patience), "The message sent is not on the page. \(onScreen(app))")
        XCTAssertTrue(sent.label.hasPrefix("You"), "The message sent is not the member's own: \(sent.label)")
        let emptied = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == nil OR value == '' OR value == %@", "Write a message"), object: field)
        XCTAssertEqual(XCTWaiter().wait(for: [emptied], timeout: patience), .completed, "The field kept the message sent. \(onScreen(app))")
        reveal(sent, in: app)
        keep(app, "case-messages-\(look)")

        // A responder's page of the same case has it.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: patience), "Back did not come to Profile. \(onScreen(app))")
        openResponderCases(app)
        let theirsNow = find(app, "case.01JC0000000000000000000CA3")
        XCTAssertTrue(theirsNow.waitForExistence(timeout: patience), "Cases to look at does not list CA3. \(onScreen(app))")
        reveal(theirsNow, in: app)
        theirsNow.tap()
        XCTAssertTrue(find(app, "case.reporter").waitForExistence(timeout: patience), "CA3's responder page did not open. \(onScreen(app))")
        let found = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "case.message.", "Still there at noon.")).firstMatch
        reveal(found, in: app)
        XCTAssertTrue(found.exists, "The responder's page does not have the reporter's message. \(onScreen(app))")

        // CA1, closed: its message, and no field.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let closedLink = find(app, "cases.closed")
        XCTAssertTrue(closedLink.waitForExistence(timeout: patience), "Back did not come to the list. \(onScreen(app))")
        reveal(closedLink, in: app)
        closedLink.tap()
        let ca1 = find(app, "case.01JC0000000000000000000CA1")
        XCTAssertTrue(ca1.waitForExistence(timeout: patience), "Closed does not list CA1. \(onScreen(app))")
        reveal(ca1, in: app)
        ca1.tap()
        XCTAssertTrue(find(app, "case.outcome").waitForExistence(timeout: patience), "CA1's page did not open. \(onScreen(app))")
        let closed = find(app, "case.messages.closed")
        reveal(closed, in: app)
        XCTAssertEqual(closed.label, "This case is closed. No more messages.")
        XCTAssertTrue(find(app, "case.message.01JC00000000000000000000M3").exists, "A closed case does not show its messages. \(onScreen(app))")
        XCTAssertFalse(find(app, "case.message.field").exists, "A closed case has a field for a message. \(onScreen(app))")
        keep(app, "case-messages-closed-\(look)")

        let shown = appInfo(app)
        let asks = served(shown)
        let trail = shown.components(separatedBy: "stand-in server:").first ?? shown
        XCTAssertTrue(asks.contains("case message CA3 from reporter"), "The message did not go as the server takes it: \(asks)")
        XCTAssertTrue(trail.contains("case: message sent"), "App info did not keep \"case: message sent\".")
        for word in ["Still there", "noon", "Second Tester", "01JC"] {
            XCTAssertFalse(trail.contains(word), "The trail holds \"\(word)\".")
        }
        app.terminate()
    }

    /// "-responder -noOpenCases": nothing open; Closed is still there.
    private func respondersNone(look: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-look", look, "-responder", "-noOpenCases"]
        app.launch()
        openResponderCases(app)
        expect(app, "cases.none", "No open cases.")
        XCTAssertTrue(find(app, "cases.closed").exists, "No open case hides Closed. \(onScreen(app))")
        keep(app, "cases-none-\(look)")
        app.terminate()
    }

    /// Profile, then Cases to look at, below My cases.
    private func openResponderCases(_ app: XCUIApplication) {
        openProfile(app)
        XCTAssertTrue(find(app, "row.friends").waitForExistence(timeout: patience), "Profile has no Friends counter. \(onScreen(app))")
        let row = find(app, "row.responder-cases")
        reveal(row, in: app)
        XCTAssertEqual(row.label, "Cases to look at")
        let page = app.navigationBars["Cases to look at"]
        tapUntil(row, in: app, shows: page)
        XCTAssertTrue(page.waitForExistence(timeout: patience), "Cases to look at did not open. \(onScreen(app))")
    }

    /// Profile, then My cases, under My proposals: below the fold, where a
    /// list draws no row until it is scrolled to.
    private func openMyCases(_ app: XCUIApplication) {
        openProfile(app)
        XCTAssertTrue(find(app, "row.friends").waitForExistence(timeout: patience), "Profile has no Friends counter. \(onScreen(app))")
        let row = find(app, "row.my-cases")
        reveal(row, in: app)
        // Tapped again if the page did not open: an open tab tapped scrolls
        // its page to the top, and a row found while it still moves is
        // tapped where it was (2026-12-02).
        let page = app.navigationBars["My cases"]
        tapUntil(row, in: app, shows: page)
        XCTAssertTrue(page.waitForExistence(timeout: patience), "My cases did not open. \(onScreen(app))")
    }

    /// Scan a cat with one photo from the stand-in camera, said to be
    /// `cat` from "Browse all" (no model here, so nothing is chosen first),
    /// and sent: the cat met is on screen.
    private func scanOne(_ app: XCUIApplication, cat: String = "c1") {
        openScan(app)
        let take = find(app, "scan.take")
        XCTAssertTrue(take.waitForExistence(timeout: patience), "Scan a cat has no way to take a photo. \(onScreen(app))")
        take.tap()
        expect(app, "scan.count", "1 photo")
        let browse = app.buttons["which.browse"].firstMatch
        tapUntil(app.buttons["scan.send"].firstMatch, in: app, shows: browse)
        XCTAssertTrue(browse.waitForExistence(timeout: patience), "Ready did not ask which cat. \(onScreen(app))")
        let tile = app.buttons["browse.\(cat)"].firstMatch
        tapUntil(browse, in: app, shows: tile)
        XCTAssertTrue(tile.waitForExistence(timeout: patience), "Browse all does not list \(cat). \(onScreen(app))")
        let met = find(app, "met.name")
        tapUntil(tile, in: app, shows: met)
        XCTAssertTrue(met.waitForExistence(timeout: patience), "Choosing a cat did not open the cat met. \(onScreen(app))")
        expect(app, "scan.sent", "Sent: 1 photo")
    }

    /// Scan a cat (docs/ui-v4-spec.md, §12 to §16): six photos, two of
    /// them from the gallery, and one more taken out; "Ready", and "Which
    /// cat is it?" with the model's three closest, the best chosen first;
    /// "Meet", and the cat met, where the photos go as one encounter, the
    /// second failing once; then the post, and the feed with the post
    /// first, the server answering `not_ready` to the first try. Then a
    /// second encounter, of a new cat: its name and every kind of answer,
    /// "Add cat", the post naming it, and the feed. What the made-up server
    /// was asked is read back from App info.
    private func scan(look: String) {
        let app = XCUIApplication()
        // "-model": a stand-in model ranks the made-up cats, Shachor first.
        app.launchArguments = ["-uiTesting", "-look", look, "-uploadFailsOnce", "-postNotReadyOnce", "-model"]
        app.launch()
        openScan(app)
        XCTAssertTrue(find(app, "scan.gallery").exists, "Scan a cat has no way to choose from the gallery. \(onScreen(app))")
        XCTAssertFalse(find(app, "scan.send").exists, "Ready is offered with no photo. \(onScreen(app))")
        keep(app, "camera-empty-\(look)")

        // Four from the (stand-in) camera, then two from the gallery.
        for taken in 1...4 {
            find(app, "scan.take").tap()
            expect(app, "scan.count", taken == 1 ? "1 photo" : "\(taken) photos")
        }
        find(app, "scan.gallery").tap()
        expect(app, "scan.count", "6 photos")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "scan.mark.gallery").count, 2, "The two gallery photos are not marked. \(onScreen(app))")
        within(app, ["scan.close", "scan.send", "scan.take", "scan.flip", "scan.gallery"])
        keep(app, "camera-photos-\(look)")

        // One can be taken out before "Ready".
        find(app, "scan.take").tap()
        expect(app, "scan.count", "7 photos")
        find(app, "scan.remove.7").tap()
        expect(app, "scan.count", "6 photos")

        // "Which cat is it?": the model's three closest, in its order, the
        // best chosen first, so "Meet" names it; "New cat" and "Browse all".
        let asked = app.staticTexts["Which cat is it?"]
        tapUntil(app.buttons["scan.send"].firstMatch, in: app, shows: asked)
        XCTAssertTrue(asked.waitForExistence(timeout: patience), "Ready did not ask which cat. \(onScreen(app))")
        let best = find(app, "scan.candidate.1")
        XCTAssertTrue(best.waitForExistence(timeout: patience), "Which cat is it? shows no guess. \(onScreen(app))")
        expect(app, "scan.meet", "Meet Shachor")
        XCTAssertEqual(best.label, "Shachor, best match", "The best match is not first.")
        XCTAssertEqual(best.value as? String, "chosen", "The best match is not chosen to begin with.")
        let mitzi = find(app, "scan.candidate.2")
        XCTAssertEqual(mitzi.label, "Mitzi", "The model's second is not second.")
        XCTAssertEqual(find(app, "scan.candidate.3").label, "A cat with no name yet", "The model's third is not third.")
        XCTAssertTrue(find(app, "which.new").exists && find(app, "which.browse").exists, "Which cat is it? has no New cat or Browse all. \(onScreen(app))")
        keep(app, "which-cat-\(look)")
        // Another chosen, and "Meet" follows it; then back to the best.
        mitzi.tap()
        expect(app, "scan.meet", "Meet Mitzi")
        best.tap()
        expect(app, "scan.meet", "Meet Shachor")
        tapUntil(app.buttons["scan.meet"].firstMatch, in: app, shows: find(app, "met.name"))

        // The cat met. The photos go now, as one encounter: the second's
        // upload fails once, the screen says so in words, and the other
        // five go on.
        expect(app, "met.name", "Shachor")
        XCTAssertTrue(find(app, "met.done").exists && find(app, "met.post").exists, "The cat met has no Done or Post. \(onScreen(app))")
        within(app, ["met.back", "met.name", "met.done", "met.post"])
        let retrying = find(app, "scan.retrying")
        XCTAssertTrue(retrying.waitForExistence(timeout: patience), "A failed upload is not said on screen. \(onScreen(app))")
        // Its words, read at once: asked for after the retry, the line is
        // gone and the question fails (a slow Mac, 2026-11-29).
        let why = retrying.label
        XCTAssertTrue(why.contains("took too long"), "The screen does not say why it is retrying: \(why)")
        // The other five are not held up: they are sent while the second
        // still waits for its retry. Said by the screen's own state, not
        // by a clock: a short wait failed on a busy simulator.
        expect(app, "scan.progress", "5 of 6 sent")
        XCTAssertTrue(retrying.exists, "Five were sent only once the second was retried: the others were held up. \(onScreen(app))")
        keep(app, "met-retrying-\(look)")

        // The sixth comes only with the retry, which waits twenty seconds
        // on purpose: the patience counts from after it (2026-11-30).
        expect(app, "scan.sent", "Sent: 6 photos", within: retry + patience)
        XCTAssertFalse(find(app, "scan.retrying").exists, "Sent, and still retrying. \(onScreen(app))")
        keep(app, "met-\(look)")

        // The post: the six photos, the cat, a line typed, Location on.
        let words = find(app, "post.text")
        tapUntil(app.buttons["met.post"].firstMatch, in: app, shows: words)
        XCTAssertTrue(words.waitForExistence(timeout: patience), "Post did not open the post. \(onScreen(app))")
        XCTAssertEqual(find(app, "post.photos").label, "6 photos", "The post does not hold the six photos.")
        expect(app, "post.cat", "Shachor")
        let region = app.switches["post.region"].firstMatch
        XCTAssertTrue(region.exists, "The post has no Location. \(onScreen(app))")
        XCTAssertEqual(region.value as? String, "1", "Location is not on by default.")
        words.tap()
        words.typeText("Asleep by the fountain.")
        keep(app, "post-\(look)")
        app.buttons["newpost.post"].firstMatch.tap()
        XCTAssertTrue(gone(words), "Post did not end Scan. \(onScreen(app))")

        // Feed: the post first, once the server has it. The first try was
        // answered `not_ready`, and it went again with no tap.
        switchTab(app, "Feed")
        let mine = app.staticTexts["Asleep by the fountain."].firstMatch
        XCTAssertTrue(mine.waitForExistence(timeout: patience), "The post is not in the feed. \(onScreen(app))")
        let older = app.staticTexts["By the library steps again, asleep in the sun."].firstMatch
        XCTAssertTrue(!older.exists || mine.frame.minY < older.frame.minY, "The new post is not first. \(onScreen(app))")
        // Made a moment ago: "Just now", never "in 0s". The line under
        // the name is the time alone (#230).
        let fresh = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@", "post.when.", "Just now")).firstMatch
        XCTAssertTrue(fresh.exists, "The new post does not say \"Just now\". \(onScreen(app))")
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "post.when.", "in ")).firstMatch.exists, "A post's age is in the future. \(onScreen(app))")
        keep(app, "home-after-post-\(look)")

        // A second encounter, of a new cat: one photo, "New cat" with its
        // name and every kind of answer given, "Add cat", then the post.
        openScan(app)
        XCTAssertFalse(find(app, "scan.send").exists, "Scan opened again with the last encounter's photos. \(onScreen(app))")
        find(app, "scan.take").tap()
        expect(app, "scan.count", "1 photo")
        tapUntil(app.buttons["scan.send"].firstMatch, in: app, shows: asked)
        // The guess first: a new cat is an answer to the cats shown.
        XCTAssertTrue(find(app, "scan.candidate.1").waitForExistence(timeout: patience), "The second encounter has no guess. \(onScreen(app))")
        let nameIdea = find(app, "new.name")
        tapUntil(app.buttons["which.new"].firstMatch, in: app, shows: nameIdea)
        XCTAssertTrue(nameIdea.waitForExistence(timeout: patience), "New cat did not open its sheet. \(onScreen(app))")
        nameIdea.tap()
        nameIdea.typeText("Hummus\n")
        // A whole page: every answer in sight, nothing folded (2026-12-02).
        choose(app, "new.coat", "Tabby")
        choose(app, "new.where", "Aranne Library")
        let friendly = find(app, "new.trait.friendly")
        reveal(friendly, in: app)
        friendly.tap()
        let traitChosen = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "chosen"), object: friendly)
        XCTAssertEqual(XCTWaiter().wait(for: [traitChosen], timeout: patience), .completed, "Tapping a trait did not choose it. \(onScreen(app))")
        XCTAssertTrue(app.staticTexts["An admin looks at every new cat before anyone else sees it."].exists, "New cat does not say an admin looks first. \(onScreen(app))")
        keep(app, "which-new-cat-\(look)")
        app.buttons["new.add"].firstMatch.tap()

        // The new cat met, by its name idea; then the post naming it.
        expect(app, "met.name", "Hummus")
        XCTAssertTrue(find(app, "met.new").exists, "The new cat met does not say an admin looks first. \(onScreen(app))")
        expect(app, "scan.sent", "Sent: 1 photo")
        keep(app, "met-new-cat-\(look)")
        let caption = find(app, "post.text")
        tapUntil(app.buttons["met.post"].firstMatch, in: app, shows: caption)
        XCTAssertTrue(caption.waitForExistence(timeout: patience), "Post did not open the post. \(onScreen(app))")
        expect(app, "post.cat", "New cat: Hummus")
        caption.tap()
        caption.typeText("A new face by the gym.")
        app.buttons["newpost.post"].firstMatch.tap()
        XCTAssertTrue(gone(caption), "Post did not end Scan. \(onScreen(app))")

        switchTab(app, "Feed")
        let newest = app.staticTexts["A new face by the gym."].firstMatch
        XCTAssertTrue(newest.waitForExistence(timeout: patience), "The new cat's post is not in the feed. \(onScreen(app))")
        let before = app.staticTexts["Asleep by the fountain."].firstMatch
        XCTAssertTrue(!before.exists || newest.frame.minY < before.frame.minY, "The new cat's post is not first. \(onScreen(app))")
        keep(app, "home-after-new-cat-\(look)")

        let shown = appInfo(app)
        // The two encounters' calls, each from its own "encounter".
        let both = served(shown)
        let split = both.lastIndex(of: "encounter place") ?? both.count
        let record = Array(both[..<split])
        let secondRecord = Array(both[split...])
        XCTAssertEqual(record.first { !ScreensUITests.feedReads.contains($0) }, "encounter place", "The encounter was not asked for first: \(record)")
        for photo in 1...6 {
            let media = record.firstIndex { $0.hasPrefix("media \(photo) ") }
            let upload = record.lastIndex(of: "upload \(photo)")
            let complete = record.firstIndex(of: "complete \(photo)")
            XCTAssertNotNil(media, "Photo \(photo) was never recorded: \(record)")
            XCTAssertNotNil(upload, "Photo \(photo) was never uploaded: \(record)")
            XCTAssertNotNil(complete, "Photo \(photo) was never confirmed: \(record)")
            if let media, let upload, let complete {
                XCTAssertTrue(0 < media && media < upload && upload < complete, "Photo \(photo) went out of order: \(record)")
            }
        }
        XCTAssertTrue(record.contains("upload 2 timed out"), "The made-up failure did not happen: \(record)")
        let started = record.filter { $0.hasPrefix("media ") }
        let gallery = started.filter { $0.contains(" gallery ") }
        XCTAssertEqual(gallery.count, 2, "Not two gallery photos: \(record)")
        XCTAssertTrue(gallery.allSatisfy { $0.hasSuffix(" no-place") }, "A gallery photo carried a place: \(record)")
        XCTAssertTrue(started.filter { $0.contains(" camera ") }.allSatisfy { $0.hasSuffix(" place") }, "A camera photo went without the place: \(record)")

        // The trail says each step by its kind and status, never an id.
        XCTAssertTrue(shown.contains("upload: media 200"), "The trail does not mark the uploads.")
        XCTAssertTrue(shown.contains("upload: retry, timed out"), "The trail does not mark the retry.")
        XCTAssertNil(shown.range(of: "[0-9A-HJKMNP-TV-Z]{26}", options: .regularExpression), "The trail holds an id.")

        // The pick, then the post: after the last photo's confirmation,
        // once each, with the cat chosen. The pick carries what the model
        // showed and its whole ranking, under its version.
        let lastComplete = record.lastIndex { $0.hasPrefix("complete ") } ?? -1
        let picks = record.indices.filter { record[$0].hasPrefix("pick ") }
        let notReady = record.indices.filter { record[$0] == "post not_ready" }
        let posts = record.indices.filter { record[$0].hasPrefix("post claim") || record[$0].hasPrefix("post no-claim") }
        XCTAssertEqual(picks.map { record[$0] }, ["pick c2 shown c2,c1,c3 ranked 3 by standin-1"], "Not one pick of the cat chosen: \(record)")
        XCTAssertEqual(notReady.count, 1, "The made-up not_ready did not happen once: \(record)")
        XCTAssertEqual(posts.count, 1, "Not one post: \(record)")
        if let pick = picks.first, let refused = notReady.first, let post = posts.first {
            XCTAssertTrue(lastComplete < pick && pick < refused && refused < post, "The pick and the post did not follow the photos: \(record)")
            let line = record[post]
            XCTAssertTrue(line.hasPrefix("post claim c2 photos ") && line.hasSuffix(" text region"), "The post is not the one written: \(line)")
            let numbers = line.dropFirst("post claim c2 photos ".count).dropLast(" text region".count).split(separator: " ")
            XCTAssertEqual(Set(numbers.map(String.init)), Set((1...6).map(String.init)), "The post does not hold every photo once: \(line)")
            XCTAssertEqual(numbers.count, 6, "The post does not hold every photo once: \(line)")
        }
        for line in [
            "model: guessed from 6 photos", "scan: guess shown, 3 cats",
            "scan: cat chosen", "upload: pick 200", "upload: post 425, not ready yet", "upload: post 201",
        ] {
            XCTAssertTrue(shown.contains(line), "App info did not keep \"\(line)\".")
        }
        XCTAssertTrue(shown.contains("model: standin-1, knows 3 cats from 4 photos"), "App info's header does not say where the model is.")
        XCTAssertTrue(app.staticTexts.matching(identifier: "app-info.credit").firstMatch.exists, "App info does not credit the model.")
        XCTAssertFalse(shown.contains("fountain") || shown.contains("Shachor"), "App info holds what was written or a cat's name.")

        // The new cat: its pick ("new", an answer to the cats shown), then
        // its proposal, after the photo's confirmation, once, with the
        // answers given; then the post, naming that proposal (the stand-in
        // takes a claim only of a proposal it has, for this encounter).
        XCTAssertGreaterThan(secondRecord.count, 0, "The second encounter asked the server nothing: \(both)")
        let confirmed = secondRecord.lastIndex { $0.hasPrefix("complete ") }
        let proposals = secondRecord.indices.filter { secondRecord[$0].hasPrefix("proposal ") }
        let named = secondRecord.indices.filter { secondRecord[$0].hasPrefix("post ") }
        XCTAssertEqual(proposals.map { secondRecord[$0] }, ["proposal 1 name coat tabby region library traits friendly"], "Not one proposal with the answers given: \(secondRecord)")
        XCTAssertEqual(named.map { secondRecord[$0] }, ["post proposal 1 photos 7 text region"], "Not one post naming the new cat: \(secondRecord)")
        let newPicks = secondRecord.indices.filter { secondRecord[$0].hasPrefix("pick") }
        XCTAssertEqual(newPicks.map { secondRecord[$0] }, ["pick new shown c2,c1,c3 ranked 3 by standin-1"], "The new cat's pick is not the answer to the guess: \(secondRecord)")
        if let confirmed, let pick = newPicks.first, let proposal = proposals.first, let post = named.first {
            XCTAssertTrue(confirmed < pick && pick < proposal && proposal < post, "The pick, the proposal and the post did not follow the photo: \(secondRecord)")
        } else {
            XCTFail("The photo, the pick, the proposal or the post is missing: \(secondRecord)")
        }
        for line in ["scan: new cat", "upload: proposal 200", "scan: post queued, a new cat"] {
            XCTAssertTrue(shown.contains(line), "App info did not keep \"\(line)\".")
        }
        // The trail names no new cat, no place and nothing written.
        let trail = shown.components(separatedBy: "stand-in server:").first ?? shown
        for word in ["Hummus", "gym", "library", "Library", "tabby"] {
            XCTAssertFalse(trail.contains(word), "The trail holds \"\(word)\".")
        }
        XCTAssertFalse(shown.contains("Hummus"), "App info holds the name idea.")
        app.terminate()
    }

    /// Photos still waiting when the app is closed go at the next launch,
    /// with no tap. Then a flow kept that is not whole is dropped, and
    /// photos left with no cat said go when the member says so.
    func testPhotosLeftWaitingGoAtTheNextLaunch() {
        let first = XCUIApplication()
        first.launchArguments = ["-uiTesting", "-look", "light", "-offline"]
        first.launch()
        openScan(first)
        find(first, "scan.take").tap()
        expect(first, "scan.count", "1 photo")
        find(first, "scan.gallery").tap()
        expect(first, "scan.count", "3 photos")
        find(first, "scan.send").tap()
        // No model here: nothing is chosen, and "Meet" waits for a cat.
        let browse = first.buttons["which.browse"].firstMatch
        XCTAssertTrue(browse.waitForExistence(timeout: patience), "Ready did not ask which cat. \(onScreen(first))")
        XCTAssertFalse(first.buttons["scan.meet"].firstMatch.isEnabled, "Meet can be tapped with no cat chosen. \(onScreen(first))")
        browse.tap()
        first.buttons["browse.c1"].firstMatch.tap()
        // The photos are kept to send, and the screen says it will retry.
        XCTAssertTrue(find(first, "scan.retrying").waitForExistence(timeout: patience), "With no server, the screen does not say it will retry. \(onScreen(first))")
        first.buttons["met.post"].firstMatch.tap()
        let post = first.buttons["newpost.post"].firstMatch
        XCTAssertTrue(post.waitForExistence(timeout: patience), "Post did not open the post. \(onScreen(first))")
        XCTAssertEqual(find(first, "post.photos").label, "3 photos", "The post does not hold the three photos.")
        post.tap()
        XCTAssertTrue(gone(post), "Post did not end Scan. \(onScreen(first))")
        first.terminate()

        let second = XCUIApplication()
        second.launchArguments = ["-uiTesting", "-look", "light", "-keepQueue"]
        second.launch()
        // Nothing is tapped: the queue goes by itself. The flow ended with
        // "Post", so Scan opens on an empty camera.
        let shown = appInfo(second)
        XCTAssertTrue(shown.contains("upload: 3 waiting from before"), "The second launch did not find the queue.")
        var record = served(shown)
        for _ in 0..<10 where !record.contains(where: { $0.hasPrefix("post claim") }) {
            // App info is read once: it is opened again to read it again.
            second.navigationBars.buttons.element(boundBy: 0).tap()
            record = served(appInfo(second))
        }
        XCTAssertEqual(record.first { !ScreensUITests.feedReads.contains($0) }, "encounter place", "The encounter was not asked for first: \(record)")
        for photo in 1...3 {
            XCTAssertTrue(record.contains("complete \(photo)"), "Photo \(photo) was not sent at the next launch: \(record)")
        }
        // The pick and the post, after the photos.
        let lastComplete = record.lastIndex { $0.hasPrefix("complete ") } ?? -1
        let posted = record.firstIndex { $0.hasPrefix("post claim c1 photos ") }
        XCTAssertNotNil(posted, "The post naming the cat was not sent: \(record)")
        XCTAssertTrue((posted ?? -1) > lastComplete, "The post went before the photos: \(record)")
        XCTAssertTrue(record.contains { $0.hasPrefix("pick c1 ") }, "The cat chosen was not sent: \(record)")
        openScan(second)
        XCTAssertFalse(find(second, "scan.send").exists, "Scan opened with the last encounter's photos. \(onScreen(second))")
        second.terminate()

        // A flow kept that is not whole is dropped: Scan opens empty. The
        // one kept here reads as a flow, a new cat's, with a coat the
        // server does not take.
        let third = XCUIApplication()
        third.launchArguments = ["-uiTesting", "-look", "light", "-keepQueue", "-flowBroken"]
        third.launch()
        openScan(third)
        XCTAssertFalse(find(third, "met.name").exists, "A broken flow was used. \(onScreen(third))")
        XCTAssertFalse(third.staticTexts["Which cat is it?"].exists, "A broken flow was used. \(onScreen(third))")

        // A photo, "Ready", and back to the camera with it kept; then
        // Close, and "Send them": the photo goes with no cat said, and no
        // pick (none was shown), no proposal, no post.
        find(third, "scan.take").tap()
        expect(third, "scan.count", "1 photo")
        find(third, "scan.send").tap()
        let retake = third.buttons["scan.retake"].firstMatch
        XCTAssertTrue(retake.waitForExistence(timeout: patience), "Which cat is it? has no way back to the camera. \(onScreen(third))")
        retake.tap()
        expect(third, "scan.count", "1 photo")
        third.buttons["scan.close"].firstMatch.tap()
        let leaving = third.alerts["Send these photos without saying which cat?"]
        XCTAssertTrue(leaving.waitForExistence(timeout: patience), "Closing with photos did not ask first. \(onScreen(third))")
        answer(leaving, "Send them")
        XCTAssertTrue(third.tabBars.buttons["Feed"].waitForExistence(timeout: patience), "Send them did not end Scan. \(onScreen(third))")
        let told = appInfo(third)
        XCTAssertTrue(told.contains("scan: kept flow dropped, not whole"), "The trail does not say the flow was dropped.")
        XCTAssertTrue(told.contains("scan: not sure"), "The trail does not say the photos went with no cat.")
        var asked = served(told)
        for _ in 0..<10 where !asked.contains(where: { $0.hasPrefix("complete ") }) {
            third.navigationBars.buttons.element(boundBy: 0).tap()
            asked = served(appInfo(third))
        }
        XCTAssertTrue(asked.contains { $0.hasPrefix("complete ") }, "The photo was not sent: \(asked)")
        XCTAssertFalse(asked.contains { $0.hasPrefix("pick") || $0.hasPrefix("proposal") || $0.hasPrefix("post") }, "Photos with no cat said made a pick, a proposal or a post: \(asked)")
        third.terminate()

        // Two photos, "Ready", and the app closed with "Which cat is it?"
        // up, as iOS may close it: the next launch opens Scan on it again,
        // the two photos kept (the reviewer, #233).
        let fourth = XCUIApplication()
        fourth.launchArguments = ["-uiTesting", "-look", "light", "-keepQueue"]
        fourth.launch()
        openScan(fourth)
        find(fourth, "scan.take").tap()
        expect(fourth, "scan.count", "1 photo")
        find(fourth, "scan.take").tap()
        expect(fourth, "scan.count", "2 photos")
        let question = fourth.staticTexts["Which cat is it?"]
        tapUntil(fourth.buttons["scan.send"].firstMatch, in: fourth, shows: question)
        XCTAssertTrue(question.waitForExistence(timeout: patience), "Ready did not ask which cat. \(onScreen(fourth))")
        fourth.terminate()

        let fifth = XCUIApplication()
        fifth.launchArguments = ["-uiTesting", "-look", "light", "-keepQueue"]
        fifth.launch()
        let scanTab = tabButton(fifth, "Scan")
        XCTAssertTrue(scanTab.waitForExistence(timeout: patience), "The tabs did not open. \(onScreen(fifth))")
        scanTab.tap()
        let again = fifth.staticTexts["Which cat is it?"]
        XCTAssertTrue(again.waitForExistence(timeout: patience), "Scan did not come back to the photos left at Which cat is it?. \(onScreen(fifth))")
        // Retake: the camera has them again, and one is taken out. The app
        // closed now must not bring back the set kept at Ready.
        let retakeAgain = fifth.buttons["scan.retake"].firstMatch
        tapUntil(retakeAgain, in: fifth, shows: find(fifth, "scan.take"))
        expect(fifth, "scan.count", "2 photos")
        find(fifth, "scan.remove.2").tap()
        expect(fifth, "scan.count", "1 photo")
        fifth.terminate()

        // Nothing comes back: a photo is taken on an empty camera, and
        // "Discard them" leaves nothing sent.
        let sixth = XCUIApplication()
        sixth.launchArguments = ["-uiTesting", "-look", "light", "-keepQueue"]
        sixth.launch()
        openScan(sixth)
        XCTAssertFalse(find(sixth, "scan.send").exists, "Scan opened with photos kept from before Retake. \(onScreen(sixth))")
        find(sixth, "scan.take").tap()
        expect(sixth, "scan.count", "1 photo")
        sixth.buttons["scan.close"].firstMatch.tap()
        let leave = sixth.alerts["Send these photos without saying which cat?"]
        XCTAssertTrue(leave.waitForExistence(timeout: patience), "Closing with photos did not ask first. \(onScreen(sixth))")
        answer(leave, "Discard them")
        XCTAssertTrue(sixth.tabBars.buttons["Feed"].waitForExistence(timeout: patience), "Discard them did not end Scan. \(onScreen(sixth))")
        let recalled = appInfo(sixth)
        XCTAssertFalse(recalled.contains("back from before"), "Photos kept from before Retake came back.")
        XCTAssertTrue(recalled.contains("scan: discarded 1 photos"), "The trail does not say the photo was discarded.")
        XCTAssertFalse(served(recalled).contains { $0.hasPrefix("encounter") }, "Photos never sent made an encounter: \(served(recalled))")
        sixth.terminate()
    }

    /// Each element lies inside the screen: a photo scaled to fill once made
    /// the cat met wider than the phone, its buttons past both edges, and
    /// nothing failed but the reviewer's eye on the pictures (#233).
    private func within(_ app: XCUIApplication, _ ids: [String]) {
        let screen = app.windows.firstMatch.frame
        for id in ids {
            let frame = find(app, id).frame
            XCTAssertTrue(screen.contains(frame), "\(id) runs past the screen's edge: \(frame) in \(screen). \(onScreen(app))")
        }
    }

    /// A menu's choice: the picker, then the item, found by its words.
    private func choose(_ app: XCUIApplication, _ id: String, _ item: String) {
        // The picker is a button; asked for as "any element", the first to
        // answer may be the row around it.
        let picker = app.buttons[id].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: patience), "There is no \(id). \(onScreen(app))")
        picker.tap()
        let option = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", item)).firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: patience), "The menu of \(id) has no \(item). \(onScreen(app))")
        option.tap()
    }

    /// Scan is an action of the tab bar (docs/ui-v4-spec.md, §3): it opens
    /// over everything, on the camera, and the tab under it stays as it
    /// was. Already open, it is left as it is.
    private func openScan(_ app: XCUIApplication) {
        let take = find(app, "scan.take")
        if take.exists && take.isHittable {
            return
        }
        let tab = tabButton(app, "Scan")
        XCTAssertTrue(tab.waitForExistence(timeout: patience), "The tabs did not open. \(onScreen(app))")
        tab.tap()
        XCTAssertTrue(take.waitForExistence(timeout: patience), "Scan a cat did not open. \(onScreen(app))")
    }

    /// A tab, with Scan ended first if it is up: the tabs are under it.
    /// On the camera with no photo, "Close"; on the cat met, "Done".
    private func switchTab(_ app: XCUIApplication, _ name: String) {
        for id in ["scan.close", "met.done"] {
            let close = app.buttons[id].firstMatch
            if close.exists && close.isHittable {
                close.tap()
                XCTAssertTrue(gone(close), "Scan did not close. \(onScreen(app))")
                break
            }
        }
        let button = tabButton(app, name)
        XCTAssertTrue(button.waitForExistence(timeout: patience), "The tabs did not open. \(onScreen(app))")
        let wasOpen = button.isSelected
        button.tap()
        // The open tab, tapped, goes back to its first page; but a small bar
        // only grows at the first tap, so the tab is tapped once more (the
        // walk found no App info row under My cases, 2026-12-01).
        if wasOpen {
            button.tap()
        }
    }

    /// A tab's button. The bar shrinks to the open tab once a page is
    /// scrolled down (`tabBarFollowsScroll`, the design's §3), and the
    /// other tabs are not there until it grows again, as a page scrolls
    /// up: the page is scrolled back up until they are, and failing that
    /// the small bar is tapped, which grows it (the walk, 2026-12-01).
    private func tabButton(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        let button = app.tabBars.buttons[name]
        // No bar yet (the app still opening): the caller waits for it.
        if (button.exists && button.isHittable) || !app.tabBars.firstMatch.exists {
            return button
        }
        for _ in 0..<4 where !(button.exists && button.isHittable) {
            app.swipeDown(velocity: .fast)
        }
        let small = app.tabBars.buttons.firstMatch
        if !button.exists && small.exists && small.isHittable {
            small.tap()
        }
        return button
    }

    /// The cats' gallery, pushed from Feed's leading circle.
    private func openCats(_ app: XCUIApplication) {
        switchTab(app, "Feed")
        let gallery = app.buttons["feed.gallery"].firstMatch
        XCTAssertTrue(gallery.waitForExistence(timeout: patience), "Feed has no way to the gallery. \(onScreen(app))")
        gallery.tap()
        XCTAssertTrue(find(app, "cats.search").waitForExistence(timeout: patience), "The gallery did not open. \(onScreen(app))")
    }

    /// Feed is on screen: its row of glass (`chrome.top`), with the
    /// gallery's circle that no other page has, can be tapped. Feed has no
    /// navigation title since the v4 design (#230).
    private func atFeed(_ app: XCUIApplication) -> Bool {
        let gallery = app.buttons["feed.gallery"].firstMatch
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND hittable == true"), object: gallery)
        return XCTWaiter().wait(for: [shown], timeout: patience) == .completed && find(app, "chrome.top").exists
    }

    private func find(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    /// Waits for an element to say exactly `label`, with the walk's one
    /// patience.
    private func expect(_ app: XCUIApplication, _ id: String, _ label: String, within: TimeInterval? = nil) {
        let element = find(app, id)
        let said = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [said], timeout: within ?? patience), .completed, "\(id) does not say \"\(label)\". \(onScreen(app))")
    }

    /// Social's first page: the tab, and the tab once more if a page
    /// pushed on it is still up (the open tab, tapped, goes back to its
    /// first page). Its pill is there.
    private func socialRoot(_ app: XCUIApplication) {
        switchTab(app, "Social")
        let pill = app.buttons["social.profile"].firstMatch
        if !pill.exists {
            tabButton(app, "Social").tap()
        }
        XCTAssertTrue(pill.waitForExistence(timeout: patience), "Social has no profile pill. \(onScreen(app))")
    }

    /// Profile, by Social's pill (docs/ui-v4-spec.md, §4, §16a).
    private func openProfile(_ app: XCUIApplication) {
        socialRoot(app)
        let page = app.navigationBars["Profile"]
        tapUntil(app.buttons["social.profile"].firstMatch, in: app, shows: page)
        XCTAssertTrue(page.waitForExistence(timeout: patience), "The pill did not open Profile. \(onScreen(app))")
    }

    /// Profile, then App info, in its settings: its whole text.
    private func appInfo(_ app: XCUIApplication) -> String {
        openProfile(app)
        let row = find(app, "row.app-info")
        reveal(row, in: app)
        let text = find(app, "app-info.text")
        tapUntil(row, in: app, shows: text)
        XCTAssertTrue(text.waitForExistence(timeout: patience), "App info did not open.")
        return text.label + "\n" + (text.value as? String ?? "")
    }

    /// What Feed reads when it opens, for Help needed's red dot (#230):
    /// a list of cases, read whenever the app starts, and nothing a flow
    /// asked for. A check of what a flow asked first passes over them.
    private static let feedReads: Set<String> = ["my cases", "open cases"]

    /// What the made-up server was asked, from App info, in order.
    private func served(_ shown: String) -> [String] {
        guard let part = shown.components(separatedBy: "stand-in server:\n").dropFirst().first else { return [] }
        // The label and the value may both hold the text: the first copy.
        return Array(part.components(separatedBy: "\n").prefix { !$0.isEmpty && !$0.hasPrefix("BGU Cats, app info") })
    }

    /// Profile has Sign out, below the screen's edge since the Blocked
    /// people row: a list draws no row it has not scrolled to. Scrolls
    /// down to it, then back up to the top, where the walk goes on.
    private func signOutBelow(_ app: XCUIApplication) -> Bool {
        let signOut = find(app, "profile.sign-out")
        for _ in 0..<6 where !(signOut.exists && signOut.isHittable) {
            app.swipeUp(velocity: .slow)
        }
        let there = signOut.exists && signOut.isHittable
        let top = find(app, "profile.me")
        for _ in 0..<6 where !(top.exists && top.isHittable) {
            app.swipeDown(velocity: .slow)
        }
        return there
    }

    /// Scrolls the feed until the element can be tapped: down first, then
    /// back up if it went past.
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<6 where !(element.exists && element.isHittable) {
            app.swipeUp(velocity: .slow)
        }
        for _ in 0..<6 where !(element.exists && element.isHittable) {
            app.swipeDown(velocity: .slow)
        }
        XCTAssertTrue(element.exists && element.isHittable, "\(element) cannot be reached. \(onScreen(app))")
    }

    /// What is on screen, in one line, for a failure's message: nobody
    /// here can open the simulator, so the job's log is all there is.
    private func onScreen(_ app: XCUIApplication) -> String {
        let texts = app.staticTexts.allElementsBoundByIndex.prefix(20).map { $0.label }
        let buttons = app.buttons.allElementsBoundByIndex.prefix(20).map { "\($0.identifier)=\($0.label)" }
        return "On screen, texts: \(texts); buttons: \(buttons)"
    }

    /// The element is gone within a few seconds.
    private func gone(_ element: XCUIElement) -> Bool {
        let away = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        return XCTWaiter().wait(for: [away], timeout: patience) == .completed
    }

    /// A system dialog's button. On a slow simulator a tap sent while the
    /// dialog still slides in can be lost, and the dialog stays up: nothing
    /// the app does can keep a system dialog up once its button is tapped
    /// (Remove in the friends walk, 2026-11-29). So the button is tapped
    /// once it can be, and once more only if the dialog is still there
    /// after the walk's patience. The first of its matches: iOS 26 reports
    /// each button of a dialog twice.
    private func answer(_ dialog: XCUIElement, _ name: String) {
        let button = dialog.buttons[name].firstMatch
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: button)
        XCTAssertEqual(XCTWaiter().wait(for: [ready], timeout: patience), .completed, "\(name) cannot be tapped in its dialog.")
        button.tap()
        if !gone(dialog), button.exists {
            button.tap()
        }
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = app.screenshot()
        let picture = XCTAttachment(screenshot: shot)
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
        // A picture named dark is dark, and one named light is light. Under
        // a system dialog iOS dims the screen behind it by about a fifth,
        // so a light one's bar is lowered by as much; still far above dark.
        let bright = ScreensUITests.brightness(shot.image)
        // An open menu dims it the same way.
        let dimmed = name.hasPrefix("terms-") || name.hasPrefix("delete-account-") || name.hasPrefix("profile-photo-menu-")
            || name.hasPrefix("friends-menu-") || name.hasPrefix("friends-remove-")
            // A sheet leaves a dimmed strip of the page above it; Add
            // friends (`invite-`) is kept under the terms' dialog too.
            || name.hasPrefix("invite-") || name.hasPrefix("feeding-")
            // The case's form and its page after "Send" are a sheet; the
            // closed case's page has its photos under its steps.
            || name.hasPrefix("case-")
            // The responders' lists have a photo on every row (#209).
            || name.hasPrefix("cases-")
            // The "+" menu on Help needed (#230), and the gallery's sort
            // menu (#231).
            || name.hasPrefix("home-help-menu-") || name.hasPrefix("cats-sort-")
        // My posts is the stand-in's photos almost edge to edge, under an
        // inline title: a light one measured 0.64. Still far above dark.
        // A friend's page has their post's photos under the chips.
        // Social has the member's posts as a grid of photos. Home's posts
        // are 4:5 since the v4 card (#230), a photo taller than the
        // screen is half of.
        // The gallery is photos in two columns and a cat's page has its
        // cover across the top since the v4 design (#231).
        let photos = name.hasPrefix("my-posts-") || name.hasPrefix("person-") || name.hasPrefix("social-") || name.hasPrefix("home-")
            || name.hasPrefix("cats-") || name.hasPrefix("cat-")
        // The achievements pop-up (docs/ui-v4-spec.md, §11) dims the whole
        // screen by 45 % under clear glass: a light one is about half as
        // bright as the page, still far above dark.
        let popup = name.hasPrefix("achievements-")
        // The map is Apple's tiles, which a simulator may draw or leave
        // blank, under the sheet: both looks are kept a little further
        // from the middle's grey than a screen of the app's own.
        let map = name.hasPrefix("map-")
        // Scan (docs/ui-v4-spec.md, §12, §13): the camera is dark in both
        // looks, and "Which cat is it?" is a sheet over the photo just
        // taken. The cat met and the post have a photo across the top.
        let camera = name.hasPrefix("camera-")
        let overPhoto = name.hasPrefix("which-")
        let hero = name.hasPrefix("met-") || name.hasPrefix("post-")
        let light = popup ? 0.4 : map || overPhoto ? 0.5 : dimmed ? 0.52 : photos || hero ? 0.58 : 0.65
        if name.hasSuffix("-dark") {
            XCTAssertLessThan(bright, map || overPhoto ? 0.42 : 0.35, "\(name) is not dark: the screen's brightness is \(bright).")
        } else if !camera {
            XCTAssertGreaterThan(bright, light, "\(name) is not light: the screen's brightness is \(bright).")
        }
    }

    /// How bright a picture is as a whole, from 0 (black) to 1 (white):
    /// the picture drawn into a single pixel.
    private static func brightness(_ image: UIImage) -> Double {
        guard let source = image.cgImage else { return -1 }
        var pixel = [UInt8](repeating: 0, count: 4)
        pixel.withUnsafeMutableBytes { bytes in
            let context = CGContext(
                data: bytes.baseAddress,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
            context?.interpolationQuality = .high
            context?.draw(source, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return (Double(pixel[0]) + Double(pixel[1]) + Double(pixel[2])) / (3 * 255)
    }
}
