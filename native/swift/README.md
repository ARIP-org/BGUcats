# native/swift/: the iPhone app, in Swift

The member app rewritten for iPhone (`docs/ROADMAP.md`, 2g). **It is what
TestFlight gets** (the owner, 2026-11-23): unfinished, in the same app as
the packed one it replaces (`native/ios/`), so every screen is seen on
the phone as it lands. **It is being redrawn to the owner's v4 design**
(`docs/ui-v4-spec.md`, 2026-12-01). **It opens on the camera** (the
owner, 2026-12-08: no loading screen, the camera at once, and the loop
of Pokémon Go for cats): the camera is the home, with the tabs and the
collection a tap away (`Home.swift`). Three tabs, Feed, Scan and Social,
the system's own bar tinted orange, where Scan brings the camera back;
the cats' gallery is pushed from Feed, and Social holds the
member's bar, achievements, the global top of every member by points and
the member's posts, with Profile and a person's page pushed from it
(friends went, the owner's word of 2026-12-02). Built so far: the frame, signing in, Home (Feed, v4:
a pinned row of glass with the gallery, "Search" and "+", folding as the
feed scrolls, and two tabs, Feed and Help needed) with the feed
(posts, their photos, the cat each names, a like, the terms asked before the first like,
a post's menu: Delete on one's own, Report on anyone else's, and the
author opening their page) and
Help needed (every open case, as emergency cards, with "I can help"), Scan a
cat (v4: a live camera that takes as many photos of one cat as the
member likes, "Ready", "Which cat is it?" with the model's three
closest, the best chosen first, "New cat" and "Browse all", the cat met
with "Done" or "Post", opening with the unlock when the cat is new to
the member, and the post), Cats (v4: the
gallery in two columns of masonry with its sort menu, "Collected", the
member's collection, every cat a slot filled once met, and a cat's page:
the cover, likes and GPA pills, About, "I fed this cat", the name poll
and Met by; the map, Apple's, opened on a cat, its habitats glowing and
the cats as photos), Social (the member's bar, the
achievements card and its pop-up, the global top, my posts),
Profile (the photo, the name, the username, the counters, the cats met,
my proposals (the new cats added and what became of them), the
settings, blocked people with Unblock, signing out and deleting the
account), a person's page with Block and Report, and "App info";
and, for every member while the account has cases, a case for a cat
that is hurt or sick, opened from an encounter or on its own, with "My
cases" in Profile, the volunteers' switch, and the Emergency case page
("I can help", "The cat is OK", Delete my case, Report a problem, the
updates and the messages; an admin's "Close…").

| File | |
|---|---|
| `BGUCatsApp.swift` | the start, and `World`: everything a screen reads from outside itself |
| `Site.swift` | which deployment the app belongs to (staging), and where Cognito answers |
| `Auth.swift` | signing in: PKCE, the tokens in the keychain, renewing them |
| `Backend.swift` | the member API, and the made-up one UI tests get |
| `Models.swift` | what the API answers with, read field by field |
| `Session.swift` | who is signed in, the account kept on the phone for the next launch (`KeptAccount`), and the terms first |
| `Terms.swift` | the terms' words and their dialog |
| `Home.swift` | the home: the camera the app opens on, the tabs and the collection a tap away, the sign-in sheet over it, and what loads behind the camera once it is live |
| `RootView.swift` | the root (the home), the tabs, and what stands in for them while the account cannot be shown |
| `TabBarMotion.swift` | the tab bar's motion: shrunk as a page scrolls down, grown again as soon as it scrolls up |
| `SocialView.swift` | Social, the third tab: the member's bar (the tab bar's glass capsule, across the screen), the achievements card and its pop-up, the global top (`TopModel`), My posts as a grid |
| `ProfileView.swift`, `MyPostsView.swift` | Profile: the photo, the name, the username, the counters (Cats, Posts), Cats met, My proposals and the cases, the settings (Language, Appearance, Privacy with Blocked people, App info), Sign out, Delete account; and the member's own posts |
| `MyProposalsView.swift` | My proposals: the new cats the member added and what became of each, and its words |
| `PersonView.swift`, `People.swift` | a person's page, with Block and Report; and what a block or an unblock tells the rest of the app (`People`), the confirmation and the report sheet (`PersonDialogs`), and their words |
| `BlockedView.swift` | Blocked people: whom the member blocked, each with Unblock |
| `AchievementsView.swift` | the achievements pop-up: the points, the level and its bar, three tiles, the badges, Earn |
| `Camera.swift` | the system's camera, for the profile photo (front first); and Scan's live camera (`CameraModel`, `CameraPreview`), with Vision finding a cat for the corner brackets (white, orange, green; red for a case), and the frames live recognition looks at and automatic photos are chosen from. `CameraModel` is asked the same things whichever camera is up: AVFoundation's here, or ARKit's |
| `Avatar.swift` | a profile photo made ready on the phone: square, upright, 512 px, a new JPEG of 200 KB at most with no metadata |
| `SignInView.swift`, `FeedView.swift`, `ScanView.swift`, `AppInfoView.swift` | those screens (the sign-in a sheet over the camera, titled by what it is asked for) |
| `HelpNeeded.swift` | Feed's Help needed: every open case (`HelpModel`, with its "I can help"), the emergency card, "Report missing"'s placeholder, the words of Feed's bar and tabs, and when the bar folds (`BarFold`) |
| `CaseView.swift` | the Emergency case page, one for every member (H7): its menu, map, updates, messages and pinned actions; an admin's "Close…" |
| `CatsView.swift`, `CatView.swift` | Cats: the gallery, and a cat's page pushed on the tab's stack |
| `CollectionView.swift` | the collection under the gallery's "Collected": the cats met (`GET /me/cats`) joined with every cat, "N of M cats" and its bar, the slots, the shine of a cat just unlocked, and their words |
| `Unlock.swift` | the unlock: what the phone knows of the collection and how it tells a first meeting (`CollectionMemory`), the badges a meeting earns that it can tell at once (`MeetingBadges`), and the moment itself (`UnlockView`: the card spinning in, the stars, the words), shown from anywhere |
| `CampusMap.swift`, `MapView.swift` | the map: what it shows (the places, their cats, which is chosen, its words) with no MapKit, and the MapKit view drawn over it |
| `NamePoll.swift` | the name poll on a cat's page: voting, taking a vote back, suggesting a name |
| `FeedingView.swift` | a cat's page's feeding card ("Last fed …", "I fed this cat") and its sheet, and their words |
| `ScanScreens.swift` | Scan after "Ready": "Which cat is it?", "Browse all", "New cat", the cat met and the post (`docs/ui-v4-spec.md`, §13 to §16) |
| `Cases.swift` | cases: the form opened from an encounter or on its own, My cases, the number to call, and every word of cases |
| `ScanFlow.swift` | where the member is in Scan a cat once the cat is said, kept on the phone and checked before it is used |
| `ReportView.swift` | the report sheet, for a post or a person: the server's six reasons, an optional note |
| `Outbox.swift` | the upload queue: photos kept on the phone until the server has them, then the pick or the proposal, and the post; and the scan flow beside it |
| `Uploads.swift` | a photo's bytes on their way to storage, through iOS's background transfers, which go on while the app is away |
| `Places.swift` | where the phone is when a photo is taken |
| `Ulid.swift` | an id made on the phone (a report's, an encounter's, a photo's), so a retry is the same request |
| `Photos.swift` | loading a picture, kept on the phone by its address without the signature and made as large as it is drawn; and the drawn ones UI tests get (and a drawn camera file with made-up EXIF, for the profile photo) |
| `Trail.swift` | the app's own account of what it did |
| `Recognition.swift` | recognition with no model: the guess and its ranking (the web app's), the vectors as the server keeps them, the manifest's part for this app, the self-test's inputs, and a photo made into the model's pixels |
| `Model.swift` | the model: downloaded from the site, checked file by file, compiled, self-tested, and run with Core ML; and the stand-ins UI tests get |
| `Recognizer.swift` | the model in the app's day: started when Scan opens, looking at an encounter's photos at "Ready" (and as they are taken while the camera is on the cat), the shared vectors, an admin's phone making the missing ones, and the guess |
| `Live.swift` | live recognition on Scan's camera: the window of the last seconds' vectors and frames, the rule for a guess (a steady top guess), how much the looks agree, and the card over the cat, its photo first |
| `Auto.swift` | automatic photos on Scan's camera: the rules for a frame worth keeping (size, sharpness, a new angle or a new view, the best of a second, six at most), the angle as the camera's place around the cat or, without one, how far the phone has turned (Core Motion), Vision's look at the picture, and the "Auto" switch |
| `ARCamera.swift` | the plain scan's back camera in ARKit: the world-tracking session and its frames (`SpaceRig`), the cat's place in the room, the full-resolution still and the torch, the view RealityKit draws (`SpaceCamera`, `SpacePreview`), and what the trail is told |
| `ARCard.swift` | the guess card in the room: what it shows (`CardFace`), its pictures (`CardArt`), its entities and how they move (`SpaceCard`: facing the camera, floating, growing in, the answer's turn and sparks) |
| `Angle.swift` | each photo's angle around the cat: where the camera stood (`Stance`), the angle a photo keeps (`ShotAngle`: azimuth from the encounter's first photo, elevation, distance), and an encounter's count of them (`Angles`) |

| | |
|---|---|
| `BGUCats.xcodeproj/` | the project, written by hand: nobody here has Xcode. Two targets, the app and its UI tests |
| `BGUCats/` | the app. Every file in this folder is compiled into it |
| `BGUCatsUITests/` | UI tests that open every screen in a simulator and keep a picture of each, in light and dark |

## Working on it without a Mac

Swift cannot be compiled on Linux. `.github/workflows/ios.yml` is the
compiler: on every pull request that touches `native/` with more than
words (a change to `*.md` alone builds nothing), the `swift` job builds
the app on a macOS runner. **Since 2026-12-02 the eyes are the owner's**:
the walk is off unless the repository variable `IOS_WALK` is `on`, every
merge of the Swift app goes to TestFlight, and he tests it on his phone
and says what is wrong. Keep the UI tests compiling and true to the
screens (the `swift` job builds them); a new screen need not add a walk
step while the walk is off. When it is on, the three `walk` jobs each run a
third of the UI tests in an iPhone simulator at the same time (every
third test in name order, `scripts/ios_walk.py`) and keep their pictures
as the run's artifacts `ios-swift-walk-1` to `-3` (`home-light.png`,
`app-info-dark.png`, ...). A compile error or a screen that does not open
fails a job, and its log says where. One Mac walked every test, one after
another, for 67 minutes until 2026-11-30; three take about a third of that.

The same job then **archives the app as the upload will**
(`scripts/ios_archive.py`): a Release build for a real iPhone, unsigned,
and a look at what came out (bundle id, build number, iOS version, icon,
privacy manifest). The `testflight` job runs the same script, so what a
pull request archived is what the owner's build uploads.

**A new Swift file needs no edit to the project:** both folders are read
whole (Xcode's "file system synchronized" groups). `tests/native` holds
the project file to what a hand edit breaks quietly: every reference
defined, one iOS version, nothing that signs.

## Rules of this app

- **One iOS version exactly, the newest** (the owner): the deployment
  target is 26.0, stated once per configuration in the project.
- **The system's own controls and materials.** No drawn glass, no copied
  tab bar: `TabView`, `NavigationStack`, `List`, the system's button
  styles. They follow the phone's settings for transparency, contrast and
  text size by themselves.
- **The look waits for the owner's new design.** The owner is drawing
  the app again in Figma, native to iOS (2026-11-30). Until it arrives a
  screen keeps the system's look and is not polished toward the old
  prototype; when it arrives every screen is restyled from it, quickly.
  So a screen's look stays in its view, apart from what it loads and
  does, and the walk's pictures of every screen, light and dark, are the
  "before" to compare with.
- **The map is Apple's** (the owner, 2026-11-30): MapKit, a cat's
  places as soft glows at the regions' middles, never a point and never
  a name; the phone's own place (the system's blue dot) only once the
  member taps locate-me (the v4 design, §9a, #231), and nothing of it
  kept or sent. A map of the app's own design,
  on real places, replaces it later (`docs/app-plan/08-milestones.md`,
  E5), so its data stays apart from its drawing: `CampusMap.swift`
  imports no MapKit, and `MapView.swift` alone is replaced.
- **No screen without a picture.** A screen comes with its step in
  `ScreensUITests`, which keeps its picture in both looks.
- **A walk is cut by launch, and each part is a test of its own.** A
  launch of the app starts from nothing, so a part needs nothing from
  an earlier one: the account's launches (`testAccountIn…`: signed out,
  a sign-in that ends, the terms), every screen signed in
  (`testEveryScreenIn…`), Scan a cat's, each in light and in dark. A
  test may take fifteen minutes on the Mac, for a hang (eight until
  2026-11-29, ten until 2026-11-30: GitHub's Macs differ by half again
  in speed, and the same test ran 342 seconds on one and 567 on
  another); one that nears half of that is split by launch the same
  way, in both looks, and the walk has room for sixteen tests (six on
  a Mac), so a split needs no change to the workflow. Profile
  took the one walk there was past its limit with every step passing
  (#150, 2026-11-27), and Friends with its invite were a pair of their
  own on a slow Mac (2026-11-29); since friends went (2026-12-02) that
  pair is Social's global top (`testSocialTopIn…`), and so is Blocked people
  (`testBlockedAndFeedingIn…`, #172; a cat's feeding joined it in #177,
  a launch after Blocked people's, rather than a fourteenth test, and
  the map in #188, a launch after the feeding's).
  On a slow Mac the every-screen walk ran 9 min 50 s and the account's
  9 min 30 s (#180, 2026-11-30), so Achievements and their failure are
  launches of their own (`testAchievementsIn…`: `achievementsLaunch`,
  `achievementsFailed`, and since 2026-12-08 the unlock's, `unlockLaunch`),
  and My proposals launches after Scan a cat's
  (`myProposalsLaunch`): the two shortest pairs. Cases are a pair of
  their own (`testCasesIn…`, #201), five launches each since #230, and
  so is the Emergency case page (`testEmergencyCaseIn…`, H7, in place of
  #209's responders' pair), five launches each. The step
  holds eighteen tests at their longest (six on each of the three Macs),
  seventeen now; past that its limit is
  raised in `.github/workflows/ios.yml`, an owner path. A TestFlight build walks
  nothing: every change walked every screen on its own pull request, and
  the upload builds and archives only.
- **The walk's waits are one `patience`, and the simulator is woken
  first.** A wait for something expected takes `patience`; a number of
  its own is only for something that must not come. A dialog's button is
  tapped through `answer`: the first of its matches, once it can be
  tapped, and once more only if the dialog is still up after `patience`
  (a tap sent while a dialog slid in was lost on a slow Mac,
  2026-11-29). Before the walk the job runs
  `WarmUpUITests`, which opens and closes the app until that is quick
  and asserts nothing: a simulator's first minutes failed the first walk
  three runs in a row with the app right (`docs/notes.md`).
- **A UI test reads no network and keeps nothing.** The app started with
  `-uiTesting` gets a made-up world (`World.standIn()`): a clock that
  stands still, a trail kept in memory, a made-up member with three
  made-up posts (the second the member's own, being checked; My posts
  adds an older public one), four made-up members with no real names and
  their points on the global top (the first two the authors of the other
  posts; the fourth left, and their page answers `gone`) and a campus of three cats (`StandInBackend`: Shachor is
  the cat of the day, the member met Mitzi twice (her page and `GET
  /me/cats` say so alike, so the collection is "1 of 3 cats"), and the
  third has no name, place, coat, description, grade or meeting), and pictures that are drawn
  (`DrawnPhotos`), so two pictures of one screen are the same picture.
  The account kept between launches is kept in memory (`MemoryAccount`),
  so every launch reads it as a first one would. Every launch opens on
  the camera, as the app does (2026-12-08): a part of the walk that wants
  the tabs reaches them by its "Feed and more" circle (`toTabs`, which
  `tabButton` goes through), and the warm-up waits for the shutter.
  `-signedOut` starts it with nobody signed in, `-termsRequired` with
  the terms not accepted, `-termsChanged` with terms that changed after
  the account was read (the first like is refused). On Scan a cat the camera
  and the gallery hand out drawn photos, the place is made up
  (`StandInPlaces`), and the stand-in plays the four upload routes;
  `-uploadFailsOnce` makes the second photo's upload time out once
  (the stand-in's retry waits twenty seconds, long enough for a slow
  Mac to read the line that says so),
  `-offline` reaches nothing, `-postNotReadyOnce` answers the first
  post `not_ready`, and `-flowBroken` leaves a kept flow that reads as
  one and is not whole (the new-cat form with a coat the server does not
  take), `-achievementsFail` answers every `GET /achievements` 503, and
  `-feedingOff` turns the account's `feeding` flag off,
  `-noProposals` leaves out the made-up member's earlier proposals,
  `-casesOff` turns the account's `cases` flag off (`cases.open`),
  `-casesNotReady` sets no number to call, `-noCases` leaves out
  the member's earlier cases, `-admin` makes the member an admin
  (`role`, who closes a case alone and reads who reported it and where
  the cat is), `-noOpenCases` leaves no case open, and `-topBelow` cuts
  the global top as read to its first two, the member's own row under
  it. A post made is first in the stand-in's feed. The upload queue is the one thing it keeps,
  in the app's temporary folder, emptied at each launch unless
  `-keepQueue` asks for what the last launch left. What the stand-in was
  asked is at the end of App info, photos by number. A new screen that reads
  the API adds its canned answers to `StandInBackend`. The network is
  reached from four files only (`Auth`, `Backend`, `Photos`, `Model`),
  each behind a protocol; a test holds that. `-model` gives the app a
  stand-in model (`StandInModel`) whose every photo gives one vector, and
  the stand-in's shared vectors rank Shachor, Mitzi (met twice) and the
  cat with no name; without it there is no model, as on a phone that has
  none yet. The look is asked of the app (`-look dark`), and
  the test checks each picture's brightness: asking the simulator for
  dark did nothing on the first run, and ten light pictures passed.
- **The trail** (`Trail.swift`) is the web app's, with its limits: the
  last eighty lines, what happened and never who. "App info" shows it.
- **The same app to Apple:** the bundle id is the packed app's,
  `org.arip.bgucats`, and the version is above it, so a build is an
  update. Nothing in the project signs it; a simulator build is signed
  "to run locally" by Xcode, with no team and no certificate, and the
  upload signs at export.
- **A screen not built says so** (`NotBuiltYet`), and never looks
  broken: the owner is using this app while it is being written.
- **The privacy manifest** (`BGUCats/PrivacyInfo.xcprivacy`) says what
  the app reads and sends. Today: the trail, the "Auto" switch and the
  account as it was last read (`KeptAccount`, since 2026-12-08: what the
  screens draw, never a token) in UserDefaults, the one API with a
  reason given; and, since
  it signs in, the account (email, name, user id), what a person does (a
  like), and the servers' counters and logs; since Scan a cat, photos
  and the precise place a photo was taken; whom a person blocked
  (Apple's Contacts, which takes in a social graph: the phone's address
  book is never read; declared with Friends, which went on 2026-12-02). The
  phone's notification address joins it with the screen that first
  sends it: a
  test fails a pull request that adds one without the other
  (`docs/privacy-data.md` has the answers). A report and its note are
  content a person made, a kind already declared for the like.
- **Signing in is the web app's, in iOS's own sheet** (`Auth.swift`,
  `web/lib/auth.js`): Cognito's page, authorization code with PKCE,
  straight to Google with its account chooser, answered at
  `org.arip.bgucats://signin`. Never in a web view: Google refuses that.
  The tokens are in the keychain, on this phone only. Signing out forgets
  them and stays in the app.
- **A sign-in that ends brings the camera back with the sign-in sheet
  up.** When the API answers 401, or Cognito refuses to renew (400,
  401), the tokens go and the session is told (`Gate.onEnded`), so
  nobody is left on a feed whose every tap fails: the tabs go with the
  account, and the sheet says why. A sign-in refused, Sign out and an
  account being deleted end the same way, each with its own line. A 429 or a 5xx from Cognito, or no connection, ends
  nothing: the call says the server could not be reached, and no stale
  token is sent, because the API's 401 to it would read as a sign-in
  that ended.
- **An identifier goes on the element itself, never on a stack around
  others.** On a container SwiftUI hands the identifier to everything
  inside, over their own: a post card's stack named `post.p1` left no
  `like.p1` to find (2026-11-23). A `Label` is such a container: its
  identifier reaches the symbol too, so a test asking `post.state.p2`
  for its label read "Clock" (2026-11-27). Make it one element
  (`.accessibilityElement(children: .ignore)` and its words as the label).
- **It belongs to staging** (`Site.swift`), as every build so far. The
  site's public `config.json` says which Cognito; it is read at launch
  and the last one read is kept for a launch with no signal.
- **The app opens on the camera, at once** (`Home.swift`; the owner,
  2026-12-08: "no loading screen, the camera opens instantly"). The
  first frame is the camera, whoever is signed in, and nothing on the
  way to it waits: `BGUCatsApp` makes the camera and starts its session
  (on its own queue, `CameraRig`) before anything is drawn, and reads
  nothing else. Behind the first frame the session reads the keychain
  and **the account kept on the phone** (`KeptAccount`, the last `Me`
  read, never a token), shows it at once and reads `GET /me` again
  behind the camera, as the web app opens with the account it last
  read; no signal or a 5xx leaves the kept one up, and a 401, a
  deleted or a banned account end as before. **Once the camera is
  live**, with the tokens kept and without waiting for the account,
  everything else loads behind it, each in the background: the upload
  queue (`Outbox.open`; a scan the last launch left half done comes
  back on the camera once it is read), the model and its shared
  vectors, the cats and the collection (`Backend.readAhead`: used by
  the screens that ask within two minutes, forgotten at any write), and
  the tabs, which read the feed's first page. **The camera is the
  home**: two glass circles on it, "Feed and more" (the tabs) and
  "Collection" (the gallery on Collected, the camera its way back),
  and from the tabs, Scan brings the camera back. The three are layers
  of one screen, never rebuilt, so the tabs are as they were left, and
  so are the camera's photos; hidden, the camera, its place, live
  recognition and automatic photos stop, and start again when it is
  back. A scan that ends on the camera (Done, Post, a case sent, photos
  sent or left) leaves it fresh for the next cat; Close is there only
  with photos taken or a case begun. **Signed out, or a first launch**,
  the camera opens all the same, and sign-in is asked for in a sheet
  over it when something needs the account: "Sign in to collect this
  cat" at Ready or a tap on the card, "Sign in to see the campus" for
  the tabs, "Sign in to see your collection"; what was asked goes on
  once signed in. The one place something stands in: the tabs asked for
  while the account is read with none kept ("Loading…", then the tabs)
  or could not be read ("The app could not start" with Try again, App
  info and Sign out), each with the camera a tap away. Every call gives
  up after twenty seconds. The trail says when each was ready, in kinds
  and milliseconds since the launch: "start: camera live in 412 ms",
  "start: account read in 980 ms", "start: model ready in 2300 ms"
  (`World.sinceLaunch`, by `Date`, never `systemUptime`).
- **The terms come before the first write** (`Session.termsFirst`, as
  `web/social/terms.js`): when `GET /me` says they are required, the
  system's dialog asks, with the web app's words; "Accept and go on"
  sends `POST /me/terms` with `terms.current` and the write goes on,
  "Cancel" sends nothing and counts nothing. A write refused with
  `terms_required` all the same (the terms changed since the account was
  read) reads the account again and asks once more, never shows the
  code. Taking a like back writes nothing others read and asks nothing.
  Each screen that writes asks the same way. The trail says "terms:
  asked", "accepted" or "declined".
- **A post's menu is the system's** (`Menu` on an ellipsis in the
  card's header). Delete, on the member's own post, asks with the
  system's alert, takes the card off at once and puts it back with the
  server's words if it refuses. Once deleted, the post leaves **every**
  list of posts (`Posts` in `FeedView.swift`): those on screen hear it,
  one out of sight drops it when it shows next, and a list read again
  leaves it out. Until 2026-12-02 only the list it was deleted in let it
  go, and Feed, which never reads itself again unasked, kept it: a post
  deleted in My posts was still in Feed, and the owner could not delete
  "some posts" (build 134). The server's lists read each post itself for
  the same reason (`_posts_now`). A single photo on a card takes no
  touch: drawn to fill and clipped, it reached over the menu above it
  for touches. Report, on anyone else's, opens a sheet
  with the server's fixed reasons (`src/common/reports.py`) in the web
  app's words and order, and an optional note of up to 280 characters;
  the report's id is made when the sheet opens, and the answer is always
  the same thank you. Neither asks for the terms: the API does not. The
  trail says "post: deleted" and "report: sent (spam)", never which post
  or what the note said.
- **Feed is the v4 design** (`docs/ui-v4-spec.md`, §4, §5; #230). No
  navigation title: a row pinned with `.safeAreaInset(edge: .top)`, of
  regular glass only: a 44 pt circle (`square.grid.2x2.fill`) that
  pushes the gallery (`feed.gallery`), the "Search" pill, and a 44 pt
  "+" (`feed.new`). The search filters the cards on the phone, a post by
  its cat or its words, a case by its title, cat or words; while it is used no further page is
  read. "+" opens Scan (the composer is reached from Scan until the
  camera flow's pull request), and on Help needed it is a menu: "Report
  emergency" (Scan in its case mode, `ScanView(asCase:)`, while the
  account has cases; the mode rides in the cover's item, `ScanOpening`) and "Report missing", a placeholder page titled with
  its name (not designed yet). **Scrolling folds the row** (`BarFold`,
  §4's phase 1): after more than 24 pt down past the last change of
  direction once above 60 pt; open again at 8 pt or less or after more
  than 24 pt up; the design's spring, a 0.2 s cross-fade with Reduce
  Motion. Folded, the pill is a magnifier joined to "+" in one piece of
  glass (`GlassEffectContainer`, `glassEffectID`, `glassEffectUnion`;
  both pieces capsules, since a union is drawn in its pieces' shape and
  two circles came out as one empty circle between the glyphs), the
  tabs fade up 20 pt, and the solid header gives way to a soft scroll
  edge. **Two tabs under the row**, Feed and Help needed, `.headline`,
  the chosen one primary with a 3 pt line as wide as its word that
  slides (`matchedGeometryEffect`), a red dot after Help needed while a
  case is open. Help needed is there for every member while the account
  has cases (`cases.open`, H7): Feed reads them once as it opens, for
  the dot, again when the tab is chosen or pulled, and when a case's
  page is gone back from.
  **The post card** (`26:248`): the author's photo, "{name} met {cat}"
  with the cat in orange and a button to its page on Feed's stack
  (`post.cat.{postId}`; not on a cat's own page, and not for a new cat
  an admin has not confirmed), the time alone ("2 hr. ago", "Just now";
  never a place, though the server may still send `region`, and
  `Post.area` still reads it), the ellipsis menu;
  the photos 4:5 with corners of 28 and the cat's name on a glass chip;
  the like; the words. Today's identifiers stay (`like.`, `author.`,
  `author.name.`, `menu.`, `post.when.`, `post.state.`). **Help needed**
  (`HelpModel`; since H7, #245): every open case (`GET /cases`), in the
  server's order, the most urgent first. **The emergency card**
  (`26:274`, no photo, `case.{caseId}`): the red "EMERGENCY" tag and how
  long ago ("12 min"; the design's "· 180 m" is left out: the phone's
  place is not read here), "Your case" on the member's own, a title from
  the first kind ("Injured cat"), "Possibly {cat} ›" to the cat's page,
  the words, the plain "Waiting over two hours" while `waiting.overdue`,
  a green "{n} on the way" from who is going, and the actions: "I can
  help" (red, prominent glass; `PUT /cases/{caseId}/going`, the terms
  first; "I'm going" once said, and a tap takes it back with `DELETE`),
  never on one's own case (the server refuses it, `own_case`); Share
  (the title and the cat, never a place); the map (Apple's Maps) only
  when the case carries a `place`. Nothing open: "No one needs help
  right now."; a failure says so with Try again. A tap opens the
  Emergency case page. The trail says "cases: help needed", "help: 5
  open", "feed: help needed", "help: opened a case", "feed: opened a
  cat", "feed: report emergency", "feed: report missing", and the API's
  "api: case going 200 in … ms", never which. The walk, as a launch of
  the cases' test: the search, the fold, a post's cat, Help needed with
  its dot and every open case, another member's card's "I can help"
  making "1 on the way", a case opened, both menu items. Feed's read of
  the cases at the start is passed over where a flow's first call is
  checked (`ScreensUITests.feedReads`).
- **A card of a kind this app does not know is skipped** (`Read.page`).
  The feed's cards of friends' votes on a cat's name (`type: "vote"`)
  went with friends (the owner, 2026-12-02): one the server still sends
  is left out, never drawn half. `FeedModel` holds the posts as
  `FeedCard`s in the server's order, a refresh putting the page in place
  whole and the next page adding the cards it did not have. A cat's name
  poll is voted on its page alone.
- **A post's author opens their page** (`openAuthor` in
  `web/social/feed.js`): on Home and on a cat's page, the author's photo
  ("Open {name}'s page") and name are each a button that pushes
  `PersonView` on the stack, and the time stays text; one's own post opens one's own page with
  "This is you", as on the web. On a person's page and in My posts the
  author is not a link: their page is already open, or it is the
  member's own list. The trail says "feed: opened an author" or "cat:
  opened an author", never whose.
- **The trail never says who.** A call is marked by its kind and its
  status ("api: feed 200 in 240 ms"), never by its address; a failure by
  its kind and number. A test reads every `trail.mark`.

- **What the app may ask the phone for** is in the project, one sentence
  each, in both configurations: the camera
  (`INFOPLIST_KEY_NSCameraUsageDescription`) and the place while the app
  is open (`INFOPLIST_KEY_NSLocationWhenInUseUsageDescription`). Asking
  without the sentence ends the app; the archive's look fails a build
  without them and prints them. The gallery is the system's picker,
  which needs no permission.
- **Scan a cat sends what the web app's upload queue sends**
  (`Outbox.swift`, `web/outbox.js`): ids made on the phone, the
  encounter with its first photo, then each photo's record, its bytes
  and the confirmation, three photos at a time. Each photo's file is
  written once to the app's own storage, with a small index beside it,
  and leaves only when the server has it; the queue goes on at the next
  launch with no tap. A failure says why on screen and holds up no other
  photo. A JPEG of 20 MB at most: a photo from the gallery is drawn again
  as one, which also leaves its own place behind, and it is sent with
  `origin: "gallery"` and no place. A camera photo carries the latest fix
  (rounded to three decimals) if the person allowed it and one has come;
  nothing waits for it. The trail says each step by kind and status
  ("upload: media 200", "upload: retry, storage, timed out"), what a
  photo weighed and how long it took ("upload: storage 204, 0.8 MB in
  3.1 s"), and when the app left the screen and came back.
- **A photo's bytes go on when the app leaves the screen** (since
  2026-12-02, `Uploads.swift`): they go through iOS's background
  transfers, which carry on while the app is in the background or
  closed; iOS wakes the app for what it finished (`AppDelegate`). The
  record and the confirmation are small and go as before. Before, the
  bytes went through the app's own session, which iOS stops when the app
  leaves the screen: on the owner's phone eight photos waited half an
  hour, every retry starting again from nothing. A photo queued before
  build 154 kept its full size (five to twenty megabytes); it is sent at
  most 2048 px on a side, made from the queue's copy, which is never
  written again. A storage slot that ran out (an hour) is asked for
  again, never a photo lost for it.
- **Scan, v4** (`ScanView.swift`, `ScanScreens.swift`, `Camera.swift`;
  `docs/ui-v4-spec.md`, §12 to §16; the web app's words where the design
  has none). Scan is the home the app opens on (above), dark, on a live
  camera (AVFoundation); over the tabs it opens only for a new post and
  "Report emergency", a task whose end is the tabs. The shutter takes as many photos of one cat as the
  member likes, each kept on the phone and shown small with a way to
  take it out; the gallery adds more (the system's picker); flash and
  the other camera are two glass circles. Vision looks for a cat about
  six times a second, on the phone, and the corner brackets go to it.
  **"Ready"** freezes the last photo behind **"Which cat is it?"**, a
  sheet at half height: the model's three closest by cover and name,
  the best chosen first (orange ring and check; an admin also sees the
  similarity), "New cat", "Browse all" (every cat in three columns,
  with a search) and **"Meet {name}"**. "Retake" goes back to the
  camera with every photo kept; Close on the camera with photos asks
  first ("Send them" sends them with no cat said, "Discard them" leaves
  nothing). The photos are sent as one encounter only once the member
  says which cat (or a new one); from "Ready" until then they are kept
  on the phone as a draft beside the queue (`Outbox.keepDraft`, its own
  `draft/` folder), so an app iOS closes while "Which cat is it?" is up
  opens Scan on them again at the next launch. Retake drops the draft:
  on the camera photos are taken out and added, and the next Ready keeps
  them as they are then. Then **the cat met**, with the photo
  just taken across the top, its name, likes and grade, what is known
  of it, "Met by: You, Just now", the upload line (why a photo is
  retrying, said in words) and, for the cases' circle, the case line.
  **"Done"** ends Scan with the meeting counted (the pick, or a new
  cat's proposal after the terms); **"Post"** opens the post: the
  photos at 4:5 (one can be left out), a description of up to 280 as
  the server counts them (code points after NFKC, so "❤️" is two), the
  cat, "Location" (on unless turned off, and what it shares said under
  it) and "Post", which asks for the terms and queues the pick (or the
  proposal) and the post behind the photos, then ends Scan. Back on
  the cat met is "not this cat": "Which cat is it?" again, the photos
  already sent. Each write waits until every photo of the encounter is
  confirmed and goes once; `not_ready` goes again with no tap,
  `already_posted` counts as sent. **A pick is what `_record_pick`
  takes:** with no model the cat chosen is the one cat shown, `ranked`
  empty, `modelVersion` `none`; with the guess shown, the pick carries
  it, and a new cat is an answer to it ("new"). Home reads the feed
  again when a post reaches the server. The trail says "scan: ready, 6
  photos", "scan: cat chosen", "upload: pick 200", "upload: post 201",
  never a cat, the words or an id.
- **What the owner asked of Scan on 2026-12-02, from build 134:**
  - **A hold on the shutter records**, up to 20 s, a red ring filling
    around the button: a frame of the live preview about every second
    becomes a photo of the encounter (`CatWatcher.burst`, made upright on
    the frames' queue). The server takes photos, not video, so a hold is
    the video enrolment of CLAUDE.md as photos. A tap still takes one.
  - **For a case the shutter is red with the case's mark**, and the
    corner brackets are red.
  - **The Scan tab brings the camera back**, the app's home since
    2026-12-08 (until then it showed the cats' gallery under a camera
    opened over it, so closing the camera landed there).
  - **Feed's "+" opens a new post** (`ComposeScreen`): the library opens
    first; more photos come from the library or the camera ("Add" there
    goes back to the post); then the words, the cat ("Which cat is it?",
    the model's guess over these photos, "Choose {name}", Browse all, New
    cat) and Location. Nothing is sent before "Post", which sends the
    photos as one encounter with the cat said and the post behind them.
    Leaving with photos or words asks first. A new post keeps no draft.
  - **New cat is a whole page**: the name to suggest, what it is like
    ("About", up to 280 characters, which becomes the cat's description
    on its page once an admin adds it), its coat, where it hangs out and
    its traits, all in sight.
  - **Photos are sent at most 2048 px on their longest side**, and the
    library's are decoded straight to that size and read side by side:
    twenty chosen photos read one by one at full size looked stuck.
- **The model runs on the phone, and only ranks** (`Recognizer`,
  `Model.swift`; CLAUDE.md, "Recognition in the app"). It is the
  labeling desk's model, MegaDescriptor-T-224, published for this app as
  Core ML with 8-bit weights, 27 MB (`make model-publish`, the
  manifest's `coreml` part; `research/FINDINGS.md`, round 4). Scan
  starts it in the background when it opens, never inside a tap. The
  first time, the phone downloads it from the site's `/model/` file by
  file, each checked by its size and SHA-256 (in Low Data Mode it asks
  first, below), compiles it and keeps it out of backups; every time it loads, it runs
  the self-test (three inputs built from the exporter's formulas, held
  equal to them by a Linux test). A file whose vectors fall below the
  published floor where Core ML puts it is tried once more on the CPU
  alone; failing that too, it is kept and marked refused, so a model that
  gives other numbers than the original is never used and that version is
  never downloaded again on that phone (a new version is a new chance). It runs where Core ML puts it, the Neural
  Engine where it can. "Ready" hands it the encounter's photos, up to
  eight spread over it, each read at 1024 px, its centre square scaled
  to 224 (the web app's `pixelsOfBlob`); their vectors stay in memory.
  "Which cat is it?" shows its three closest when the guess comes (on
  an admin's phone still learning the labeled photos, it waits up to
  twenty seconds for them, so the first guess is not made against half
  the campus), the best chosen first, and for an admin the similarity. Each
  cat scores the mean over the photos of its best labeled photo (the
  web app's `rank`). It matches against the labeled photos' vectors for
  its own version (`GET /api/recognition/vectors`), never another
  model's; an admin's phone makes the ones no phone has made yet from
  the labeled photos and shares them, as an admin's browser does for
  the web model, so every other phone downloads numbers, not photos.
  The guess is kept with the flow, and the pick sends it: the cats
  shown, the whole ranking and the model's version, so "Not sure" and a
  new cat are answers to it too. App info credits the model (its
  licence, CC BY-NC 4.0, asks for that, and allows no commercial use)
  and says where it is; the trail says how long each step took, never
  which cat.
- **Live recognition: the camera says which cat it may be** (`Live.swift`,
  `Camera.swift`, `ScanView.swift`; the owner, 2026-12-02: "like Pokémon
  Go", and 2026-12-03 after trying it on a cat; `docs/ui-v4-spec.md`,
  §12a). On Scan's plain camera, with a cat in view, a glass card sits
  just above the cat's box and moves with it; with ARKit's camera and a
  place for the cat in the room it is the same card in 3D, over the cat
  (the next entry). Its accent is the guessed
  cat's cover photo, a rounded square of 96 pt: people who do not know a
  cat's name know its face. Under it, small, **"{name}?"** and, smaller,
  "met N×". While the app is unsure it is the same card with a cat's
  outline where the photo will be and **"?"** under it, so it never
  changes size when a guess comes; the change is a cross-fade. The
  question mark never goes: on this campus the model's first guess is
  right about one time in three and the right cat is in its first three
  about three times in four (`research/FINDINGS.md`, round 3), so the
  photo is a guess the member confirms, never a verdict. The model ranks;
  it never decides.
  - **No number on the card, for anyone.** The first version showed an
    admin the similarity ("0.49"). An admin still reads it in "Which cat
    is it?", which a tap on the card opens. The whole card is the tap. It
    is read aloud as "Maybe Guju, met once" or "A cat, not known yet",
    and its words follow the phone's text size.
  - **The brackets' colour says how settled the guess is** (`CatBrackets`):
    white while looking, with no cat; orange with a cat in view and no
    settled guess; green once the guess has held, by the one rule below.
    Their stroke also grows a little with how much the window's looks
    agree: the share of them whose own first cat is the window's
    (`LiveWindow.agreement`). Green is agreement over the window,
    not the chance that it is right: no probability is made up and nothing
    is compared with a score, so a cat the model does not know can go
    green on a wrong photo. A case's camera stays red whatever is seen,
    and a new post's is as it was. The colour changes with a short fade.
  - **How it looks.** Vision already finds the cat about six times a
    second (`CatWatcher`). While live recognition is on, a frame the cat
    is found in is cut to the cat's box with a margin (a square of the
    box's longer side plus 15% on each side, where the frame has room)
    and made into a vector by the same model and the same pixels as a
    photo (`Recognizer.glance`, `Pixels`, `Engine`), off the main thread,
    at most twice a second (`CatWatcher.liveEvery`) and one at a time:
    the next frame is not made until the last was looked at.
  - **A burst, not a frame, and the photos with it.** The last four
    seconds of vectors, eight at most (`LiveWindow`), are ranked together
    by the code that ranks an encounter's photos (`Ranking.rank`), and
    with them the vectors of the photos already taken of this cat, by the
    camera itself or by hand (`Recognizer.seen`; they are looked at as
    they come while the camera is on the cat). So the guess gets better
    as the member walks around the cat. A cat gone from view for a moment
    (0.8 s, when the brackets let go), a box that shares nothing with the
    last one (another cat) or the other camera empties the window; the
    photos stay.
  - **One rule, and it is not a score.** A cat shows once the window
    holds three vectors and the top guess has been the same cat for three
    updates in a row. There is no confidence threshold, because none has
    been earned: the manifest ships `thresholds: null`, since the scores
    of right guesses, wrong guesses and cats never seen overlap. So a cat
    the model does not know often gets a wrong photo with its "?". A real
    "not one we know" waits for thresholds earned from the live record.
    The second version added no number to the window's rules.
  - **Pointing sends nothing; a tap asks.** A tap on the card opens
    "Which cat is it?" on the guess as it stood, made before the member
    says anything: its three closest, "Browse all", "New cat". With
    photos taken (the usual case with automatic photos on) they are the
    encounter's photos: the tap is "Ready" on that guess, they are kept
    as the scan's draft, and "Retake" goes back to the camera with every
    one kept. With none taken, the window's last four whole frames (half
    a second apart at least) are held in memory, "Not sure" is where
    "Retake" is and goes back with nothing kept, and only the answer
    makes those frames photos (upright JPEGs, 2048 px at most, as a
    hold's frames are). Either way they go the one way photos go: one
    encounter through the upload queue, the cat met with "Encounter #N",
    the post if wanted. The pick carries the live guess, its shown cats,
    its ranking and the model's version, so the answer scores the model
    honestly; the guess's `photoCount` is the number of vectors it was
    ranked from, the window's and the photos'.
  - **Where it is.** The card stays once photos are in the strip, and
    keeps clear of the round controls at the top, of the shutter's row
    and of the strip, inside the screen (`LiveCard.place`, with the
    card's measured size). There is none for a case (red), for a new post
    or while a hold records. With no model (off, starting, or waiting for
    Low Data Mode) nothing is looked at: the card over a cat says "?",
    and a tap takes one photo, when none is taken yet, and goes on as
    "Ready" does, to the sheet as it was, "Download now" included.
  - **Battery and heat.** The model runs only with a cat in view, at most
    twice a second, and stops when Scan closes, the camera stops, a hold
    records or the app leaves the screen. The trail says "live: started",
    "live: stopped, 14 vectors", "live: card tapped, 4 frames, a guess
    from 9 vectors", "live: kept 4 frames", "live: not sure, nothing
    kept": kinds and numbers, never a cat.
  - **Not seen on a phone yet.** The second version, too, was written
    where Swift cannot be run. On the phone the owner sees whether the
    photo on the card is large enough to know a cat by, whether green
    comes too easily, and whether the card ever sits on a control. Under
    UI tests the drawn camera shows the card with the stand-in model (a
    drawn cat looked at until the guess is steady).
- **The live camera in ARKit: the card in the room, and each photo's
  angle** (`ARCamera.swift`, `ARCard.swift`, `Angle.swift`,
  `Camera.swift`, `ScanView.swift`; the owner, 2026-12-08: "I want it to
  look like Pokémon Go: AR, real 3D", and "we can also collect a lot of
  information, such as the angle each photo was taken from";
  `docs/ui-v4-spec.md`, §12a). The plain scan's back camera is an ARKit
  session drawn by RealityKit. The phone knows where it is in the room,
  the cat gets a place there, the guess card floats over that place, and
  every photo keeps the angle around the cat it was taken from. Scan
  itself asks `CameraModel` what it always asked; which camera answers is
  decided in one place (`CameraModel.settle`), and only one is ever up.
  - **Plain world tracking, and nothing of depth.**
    `ARWorldTrackingConfiguration` with gravity alignment and plane
    detection (horizontal and vertical), in a new world at each start
    (`resetTracking`, `removeExistingAnchors`). No scene reconstruction,
    no frame semantics, no depth map asked for or read: CLAUDE.md's "No
    depth sensor" holds. The model reads the same pixels as before and
    nothing else; the cat's place is for drawing the card and for
    measuring an angle, and never reaches recognition. No new permission
    and no new `Info.plist` key: ARKit asks for the camera, which Scan
    already has.
  - **Where AVFoundation's camera stays**, as it was: the front camera
    (world tracking has none), a case ("A cat needs help"), a new post,
    the drawn camera of UI tests, and a phone where
    `ARWorldTrackingConfiguration.isSupported` is false; also after an
    ARKit session fails. "Switch camera" on ARKit's camera goes to
    AVFoundation's front one, and from there back to ARKit's.
  - **The frames** are ARKit's `capturedImage`, handed to the same
    `CatWatcher` at the same rates: Vision about six times a second, a
    live frame at most twice a second and one at a time, a hold's frame
    about every second. They come on their side exactly as AVFoundation's
    do, so they are turned upright by the same code and the model sees
    the same cat. The session's own queue only decides whether a frame is
    due; the looking is on another, one frame at a time, so ARKit is
    never kept waiting.
  - **The shutter** takes ARKit's full-resolution still
    (`captureHighResolutionFrame`, with the video format ARKit recommends
    for it), which does not stop tracking; where the phone gives none,
    or none within two and a half seconds, the latest video frame, so
    the shutter is never left waiting. Either is made upright, and
    2048 px at most, before the usual JPEG. The flash is the torch of
    the device ARKit says may be configured
    (`configurableCaptureDeviceForPrimaryCamera`), on for a third of a
    second before the still and off after; a phone that names no such
    device takes the photo without it.
  - **The cat's place.** From the middle of Vision's box, a raycast
    against the planes ARKit estimates; failing that, the feature point
    of middle distance among those inside the box. Only while tracking is
    normal, and only between 0.2 and 8 metres. It is kept while the same
    cat is in view and found again for another (a box that shares nothing
    with the last one).
  - **The card in the room** (`SpaceCard`). The guessed cat's cover on a
    rounded plane, "{name}?" and "met N×" under it on a light, slightly
    see-through face, unlit so noon and dusk leave it readable, drawn by
    UIKit so any script reads. It always faces the camera, eases to the
    cat as the box moves, floats a little, grows in when it appears, and
    has a soft shadow on the ground under the cat. It is drawn larger the
    farther the cat is, so it reads the same from one metre or four. With
    Reduce Motion it neither floats nor turns.
  - **The same rules as the 2D card.** The name always ends in its
    question mark, through the same function; no number is on it or
    handed to it; "unsure" is the same card with a cat's outline and "?";
    a tap on it is the 2D card's tap; VoiceOver reads the same words from
    a stand-in where the 2D card would be (`scan.live`). The brackets
    stay 2D, with their colours.
  - **With no place for the cat, the 2D card.** Tracking limited, no
    surface found, the first second, or any camera but ARKit's: the card
    of `Live.swift` over the box, so something always shows.
  - **Every photo knows its angle around the cat** (`Angle.swift`). From
    the camera's place and the cat's: the azimuth, in whole degrees
    around the vertical from the encounter's first photo (positive when
    the member stepped to their right); the elevation, the camera's
    height angle over the cat; the distance in metres, to a tenth; and
    which tracking world it is of, since a session that starts again has
    a new zero. For the shutter, a hold's frames and automatic photos. It
    is the camera's place, not the cat's pose: a cat that turns round
    shows another side to a camera that has not moved.
  - **Kept on the phone, not sent yet.** `Chosen.angle` in memory and
    `DraftShot.angle` in the scan's draft, optional, so a draft kept by
    an older build is read as it was. The upload sends none of it: the
    photo record has no field for it until a server change adds one.
    That change is small on this side: `Outbox.Item` takes the angle from
    `Chosen`, and `PhotoStart`'s body (`POST /api/encounters/{id}/media`)
    gains the four numbers under these names.
  - **The camera's own photos use it.** "A new angle" is 25° or more
    around the cat from every photo kept, where the cat has a place; a
    twist of the wrist no longer counts there. Core Motion's turn is
    still the measure with no place for the cat.
  - **The answer's moment.** When "Which cat is it?" opens over a cat
    ARKit's camera was on, the session stays up behind the still, looking
    at nothing, for 30 seconds at most (`CameraModel.wait`). On "Meet",
    with the photos already in the queue, ARKit's picture comes back for
    about a second: the card, now with the cat the member chose and no
    question mark (it is their answer, not a guess), turns twice with a
    burst of sparks (`ParticleEmitterComponent`) where the cat was, or a
    step in front of the camera when that place is out of view. Then the
    cat met, as ever. There is none for a new cat, with another camera,
    or after the 30 seconds.
  - **Paused when it should be.** The session is paused when Scan closes
    or its camera leaves the screen for anything but that question, and
    when the app leaves the screen (`willResignActive`); it runs again,
    in a new world, when the app is back and Scan still wants it. An
    interruption ends the same way. On the home (the app opens on the
    camera), the session starts with the app, as the camera does; under
    the tabs or the collection the camera is stopped, which pauses it,
    and it runs again when the camera is back.
  - **The trail** says how it went, in kinds and numbers: "ar: started,
    world 1", "ar: tracking limited (initializing)", "ar: tracking
    normal" (six such lines a start at most), "ar: kept for the answer",
    "ar: caught, where the cat was", "ar: paused, 142 looks, 131 placed,
    tracking changed 3 times"; and a photo's line ends ", azimuth 52°,
    0.9 m" when it has an angle.
  - **Not seen on a phone yet**, none of it: it was written where Swift
    is not compiled and no simulator has an ARKit camera. On the phone
    the owner sees whether the card sits over the cat or beside it,
    whether it reads in daylight and is the right size, whether its
    words are the right way up, whether the sparks show, how warm the
    phone gets with ARKit, Vision and the model together, whether the
    still is sharp and the torch lights it, and whether the angles in the
    trail are the walk he made. Under UI tests nothing of it runs: the
    simulator has no world tracking, so they keep the drawn camera and
    the 2D card.
- **Automatic photos: the camera chooses the moment** (`Auto.swift`,
  `Camera.swift`, `ScanView.swift`; the owner, 2026-12-03: "make it
  choose when to take a photo and take it automatically, but leave the
  option to take a photo by hand"). With the camera on a cat it takes a
  photo by itself when a frame is worth keeping. What decides how well a
  cat is recognised later is how different its photos are
  (`research/FINDINGS.md`, round 2: enrolment diversity nearly doubled
  top-1), so a photo is taken for a new view: it is CLAUDE.md's "pan the
  camera around the cat" with nobody holding a button. The shutter is as
  it was beside it: a tap takes a photo, a hold records.
  - **With what the phone has.** The frames are the ones live
    recognition already gets, from whichever camera is up: the whole
    video frame, upright, at the video's own size, at most twice a second
    and one at a time. Vision gives the cat's box and its look at the
    picture; ARKit's camera gives where it stands around the cat, and
    Core Motion how far the phone has turned when there is no such place;
    the model gives the frame's vector when there is a model. A video
    frame makes no shutter sound.
  - **A frame is a candidate when** (`AutoRules`, `AutoShots.candidate`):
    - *the cat is large and whole:* its box is at least 8% of the frame
      and does not touch two of the frame's sides or more;
    - *it is sharp:* no softer than the middle one of the eight frames
      before it. Sharpness is the variance of the edges (a Laplacian)
      over a 192-pixel patch from the middle of the cat's square, at the
      frame's own pixels (`Sharpness`), counted on the camera's queue. A
      black coat has few edges and dusk has fewer, so the number is
      compared with this cat's last frames and with no fixed value;
    - *it is new* (`AutoShots.news`): the first of the encounter; or, two
      seconds at least after the last photo, either a new angle, 25° or
      more from every photo kept, the member's own included, or the
      model's vector of the frame is less than 0.9 (cosine) from every
      kept photo's. Either is enough. The angle is the azimuth around
      the cat where ARKit's camera has the cat placed (`Stance.around`);
      only without that is it the phone's turn about the vertical. With
      no model, the angle decides, or six seconds with the cat still in
      view. The
      0.9 compares two frames of one encounter, never a frame with a
      known cat: it is about duplicates, not about who the cat is.
  - **The best of a second.** The first candidate opens a window of one
    second; the sharpest candidate in it is the one
    (`AutoRules.window`). Vision then looks at that one frame
    (`VNCalculateImageAestheticsScoresRequest`), off the main thread, one
    at a time, so once a second at most: a picture it calls a "utility"
    one is not kept. Its overall score is written in the trail and
    weighed against nothing yet: a floor for it is a number to earn from
    the trail's lines, as the model's thresholds are.
  - **The turn** (`Turning`), for when the cat has no place in the room.
    Core Motion's device motion, which asks no
    permission and needs no Info.plist key, in a frame with no compass.
    The attitude's own yaw is not used: a phone held upright is where
    its angles lose each other. The turn is the rotation rate along
    gravity, added up, which holds however the phone is held. Walking
    around a cat with the camera on it turns the phone as far as the
    walk goes around.
  - **Limits.** At most six automatic photos an encounter
    (`AutoRules.most`), inside the scan's fifty. None while the member's
    finger is on the shutter or their own photo is being made, none
    during a hold, none for a case or a new post, none with the app off
    the screen. A photo the member takes out of the strip is not taken
    again.
  - **What says so.** A soft tap of the phone
    (`UIImpactFeedbackGenerator`, `.soft`), the photo in the strip, and a
    flash of the brackets. No sound. Once an encounter, when a second or
    third photo comes from nearly where another was taken,
    "Walk around the cat" shows over the shutter for four seconds.
  - **The switch.** "Auto" among the top controls, beside the flash
    (`scan.auto`). On unless the member turned it off, and remembered in
    UserDefaults under `bgucats.scan.auto`, which the privacy manifest
    already declares.
  - **They are photos like any other:** kept in the scan's hands and, at
    "Ready" or a tap on the card, in its draft on the phone;
    nothing is sent until the member says which cat (or closes Scan and
    chooses "Send them"). The write order and the upload queue are
    untouched. Because they are photos, closing Scan after pointing at a
    cat asks "Send these photos without saying which cat?", as it does
    after a photo by hand. "A cat needs help" stays in reach until the
    member has taken a photo of their own; starting a case drops what the
    camera took by itself, never sent.
  - **The trail** says each one and why, in kinds and numbers: "auto:
    took a photo (new angle, 34°, azimuth 52°, 0.9 m), the cat 21% of
    the frame, sharpness 412, looks 31", "(first)", "(new view)", "(a
    while on)", the azimuth and the distance only with ARKit's camera on
    a placed cat; and when the
    camera stops, "auto: stopped, 4 photos of 37 frames; passed over 12
    small, 3 cut off, 9 soft, 11 nothing new, 0 plain". Those lines are
    how the rules' numbers get tuned: "copy App info" after a walk
    around a cat.
  - **Not seen on a phone yet.** Every number above (8%, 25°, 0.9, two
    and six seconds, six photos) is a first guess written where the app
    cannot run. The owner's walk around a cat says whether it takes too
    many or too few, whether dusk leaves it taking none, and how warm the
    phone gets. Under UI tests the stand-in world takes none unless a
    test starts the app with `-autoPhotos`; then the drawn camera takes a
    stand-in one.
- **In Low Data Mode the model asks first**, as the web app does in
  data-saver mode (CLAUDE.md, "In Capture"). The small reads a start
  needs go on any network: the site's `model/manifest.json`, a few
  kilobytes, each time, and the self-test, some tens of kilobytes, once
  per version; so a model already on the phone is used there as
  anywhere. Until build 154 they went over the session that refuses Low
  Data Mode, and a phone with the model compiled the day before had no
  guess at all ("model: not now (no connection)"). Only the model's
  files wait, told by the reason iOS gives
  (`networkUnavailableReason == .constrained`), not by the code, "not
  connected", which a phone with no network gives too. The trail says
  "model: waiting, Low Data Mode is on", App info "model: waiting for
  Low Data Mode to be off", and the next Scan a minute on tries again,
  so the download starts by itself once Low Data Mode is off. "Which
  cat is it?" says why there is no guess ("Guesses need a one-time 27 MB
  download, and this phone is in Low Data Mode") with "Download now",
  which downloads it over Low Data Mode this once, in the background,
  and then guesses the photos on screen. It is kept like any other, so
  it is never asked for again.
- **A new cat** (`NewCatSheet`, the web app's `NewCat` and
  `endingWrites`): a sheet over "Which cat is it?" with a name idea
  (optional, 24 at most as the server counts) and "Add cat"; folded
  under it, "Coat, place, more · optional" opens the coat and where it
  hangs out (system menus, "Not said" until chosen; the places and
  "Somewhere else") and any traits (capsules, several allowed), with the
  note that an admin looks first. The choices are the server's
  (`src/common/proposals.py`) and the places `web/regions.json`'s,
  copied into `Campus` (`Models.swift`) and held equal to both, with the
  web app's words, by a Linux test. "Add cat" sends the photos and opens
  the new cat met, by its name idea or "New cat"; its "Done" asks for
  the terms (a proposal is written for the campus) and queues the
  proposal alone, its "Post" the proposal and the post, which names it.
  The proposal (`POST /api/v1/proposals`, `proposalId` made once on the
  phone and kept with the flow) waits for every photo to be confirmed,
  the post (`claim: {proposalId}`) for the proposal; `already_proposed`
  counts as sent. The trail says "scan: new cat", "upload: proposal
  200", "scan: post queued, a new cat", never the name idea, a place or
  an id.
- **The scan flow is kept and checked** (`ScanFlow.swift`): the
  encounter, its photos, the step, the cat, the new cat's answers and
  the words are written beside the queue (`flow.json`, with the photos'
  small pictures) at every change, so a closed app opens on the same
  page. What the last launch left is read field by field: one that is
  not whole (an id that is not a ULID, no photos, a post page with no
  cat chosen, a new cat's answer the server would not take) is dropped,
  the trail says so, and Scan opens on an empty camera.

- **The tab bar grows again as soon as a page scrolls up**
  (`TabBarMotion.swift`; the owner, on TestFlight, 2026-12-02). The
  system's `.tabBarMinimizeBehavior(.onScrollDown)` shrinks it as a page
  scrolls down, and grew it back only at the very top. So the pages
  under the tabs that scroll (Feed and Help needed, the gallery, a cat's
  page, Social, Profile) tell the tabs which way they go
  (`.scrollMovesTabBar()`, their offset held between their top and their
  bottom, so a bounce or a pull to refresh is no scroll), and the tabs
  (`.tabBarFollowsScroll()`) hold the bar open (`.never`) after more than
  24 pt up, and give it back to `.onScrollDown` after more than 24 pt
  down, at the top, or when the page goes: Feed's row's thresholds.
- **A photo is kept by its address without the signature** (`NetPhotos`
  in `Photos.swift`; the web app's `stablePhotoUrl`, CLAUDE.md, "Caching
  lives in web/lib/"). The API's photo addresses are presigned S3 URLs,
  signed anew in every answer, so a cache keyed by the whole URL never
  hits. Each file is kept in the Caches folder (`photos/`, under the
  SHA-256 of its host and path; 200 MB at most, the least used going
  first by the app's own count in `index.json`, never the file system's
  dates or sizes), downloaded once at a time per photo (`PhotoLoads`),
  decoded away from the screen's thread at the size it is drawn
  (ImageIO's thumbnail, never larger than the photo), and kept in memory
  at that size (`NSCache`, 128 MB). `PhotoView` measures its place, draws
  from memory at once, and shows the small thumbnail (`preview`) until
  the larger photo comes: the feed's photos, the gallery's tiles, the cat
  of the day and a cat's cover. The feed fetches the next three posts'
  first photos as a card shows. The model's reads (`Photos.data`) stay
  whole and kept nowhere.
- **Cats** (`CatsView.swift`, `CatView.swift`; the v4 design,
  `docs/ui-v4-spec.md` §6 and §7, #231). **The gallery** is pushed from
  Feed's leading circle, the tab bar under it: every cat of `GET /cats`
  in two columns of masonry (`Masonry`, a `Layout` that puts each tile
  in the shortest column), each its photo at radius 20, of one of four
  shapes that is the cat's own (the API sends no photo's size), and its
  name alone: no place, no counter (§1). **The cat of the day** is back
  above the masonry (the owner, 2026-12-02), while nothing is searched:
  `GET /cats`' `catOfTheDay`, "Cat of the day" (the web app's words), its
  larger picture and its name, which open its page (`cats.today`), and
  no place under it. The system's
  bar holds the back circle, the "Search" pill (regular glass, filtering
  by name on the phone) and a circle that is the sort, the system's
  `Menu` with an inline `Picker`: **Most met** (the first; the cat's
  posts, the meetings people shared, as the API sends no other count of
  its meetings), **Recently seen**, **Highest GPA** (only when some cat
  has a grade: the server sends none with the `gpa` flag off) and
  **Name**, the chosen one checked; a tie goes to the cat seen last, and
  a new sort re-flows the columns with the design's spring (a 0.2 s
  cross-fade with Reduce Motion). Pull to refresh. Each state says what
  it is: loading, "No cats yet.", "No cat called “…”.", and "The cats
  could not be loaded." with Try again. The map is not here: it opens
  from a cat's page. **A cat's page** (`GET /cats/{catId}`) is pushed on
  the same stack: the cover across the top, under the bar's glass
  circles (back, and the map on this cat), fading into the page, the
  name over it (the poll's answer once read), and two glass pills, the
  cat's likes (a count: the API has no like of a cat itself) and "GPA
  3.9", which opens nothing yet (grading is #234); **About**, the bio
  with two numbers, Posts and Last seen; the feeding card; the name
  poll; and **Met by**, one row a person, their newest post of the cat,
  at most three (their photo, name, how long ago and the post's
  picture, opening their page), and "See all", the cat's posts (`GET
  /cats/{catId}/posts`) on Home's `PostCard`, through the same
  `FeedModel` (its `Source` says which list) and `postActions` (the
  delete confirmation, the report sheet, a failure's words), so a like
  there asks for the terms as on Home. No place name, coat or "You met"
  any more (§1). **A field the server left out, or sent as null, is left
  out of the page**: `Cat`'s added fields are optional, and no zero or
  dash stands in for one. `Cat` is what "Which cat?" reads: its new
  fields have defaults, so that page is as it was. The trail says "api:
  cats 200 in … ms", "api: cat 200 in … ms", "cats: 3 listed", "cats:
  opened a cat", "cat: all posts", "cat: opened an author", never a
  cat's id, a name or a search word.
- **The collection** (`CollectionView.swift`; the owner, 2026-12-02:
  "like Pokémon Go, you collect the cats you met"). The system's
  segmented `Picker` at the top of the gallery, in both its places (the
  camera's Collection circle, which opens it on Collected, and pushed
  from Feed), switches between
  **All cats** (the masonry, as above) and **Collected**: "N of M cats"
  (the cats met of every cat `GET /cats` lists, whatever is searched),
  then every cat as a square card in a grid of three columns (two at
  the largest text sizes), in the order the campus got them (the oldest
  first, `firstSeenAt`, then the id), so a slot keeps its place and
  fills where it stands; the sort's circle is hidden there. **A cat
  met** is its cover in colour at radius 20, its name and "met N×", and
  opens its page on the gallery's stack; VoiceOver hears "Mitzi, met 2
  times". **A cat not met yet** is its cover greyed and faint, "?" where
  the name would be (never the name), and VoiceOver hears "A cat not met
  yet"; a tap opens a small popover, "Meet this cat to collect it.", and
  nothing else. The search filters the slots by name as it does the
  masonry. Identifiers: `cats.showing`, `collection.count`,
  `collection.{catId}`, `collection.retry`. **What it reads:** `GET
  /me/cats`, the member's `MET#` items (B3b, `docs/data-model.md`),
  which the events Lambda keeps from their encounters: **the label when
  an admin gave one, else the member's own pick (or their post's claim
  when there was no pick)**, and nothing for a rejected encounter. So a
  pick fills a slot at once, a label that disagrees moves it to the
  labeled cat, and a rejection empties it. The app joins those with the
  gallery's `GET /cats` for names and covers (the same `NetPhotos`
  covers, so they are often in memory already): the list is every slot
  anyway, met or not, and the server signs nothing for it. A cat met
  that the list does not hold yet (one approved since it was read)
  reads the list again. **It is read each time it shows**: switching to
  it, back from a cat's page, from Scan's camera or from another tab;
  pulled to refresh; and four seconds after the upload queue goes quiet
  (`Outbox.busy` going false: an encounter's photos are in and its pick
  goes with them; the server counts it a second or two later), so a cat
  just met fills its slot on screen. Nothing is counted on the phone. A
  read that fails keeps what is on screen; with nothing yet, "Your
  collection could not be loaded." with Try again. The first-met date
  is not on the card: in three columns it does not fit beside "met N×"
  at larger text sizes, and §1 asks for less text. The trail says "api:
  my cats 200 in … ms" and "collection: 2 met", never which cat.
  **A little more Pokédex** (the owner, 2026-12-08): under "N of M
  cats", a thin orange bar of the same numbers (the system's
  `ProgressView`, hidden from VoiceOver, which hears the words), and a
  cat unlocked on this phone (below) shines once, the first time its
  slot is seen filled: a light crosses its photo, an orange ring comes
  and goes and the card lifts a little (`Shine`; with Reduce Motion, the
  ring alone). The slot itself still fills only when the server says
  so: the shine waits for it, and plays when it comes.
- **The unlock** (`Unlock.swift`; the owner, 2026-12-08: "like Pokémon
  Go, but for cats. When people interact with a cat for the first time,
  the cat is unlocked for them"; `docs/ui-v4-spec.md`, §14). When the
  member says which cat it is ("Meet", from "Which cat is it?" or
  "Browse all", the live card's too) and has not met it before, the cat
  met opens with a full-screen moment over it: the screen dimmed to
  black with an orange glow, the cat's card (its cover and name)
  spinning in on a spring, a turn and a half about its upright axis in
  perspective, its back the collection's "?" until it lands face up; a
  burst of stars and dots as it lands (`StarBurst`: `Canvas` on a
  `TimelineView`, which stops when it is over) and the success haptic;
  "New cat!", the name, "2 of 3 collected" with a bar, then each badge
  the meeting earns, "Achievement: High Five", and "Tap to continue". A
  tap or a swipe anywhere (VoiceOver's escape too) goes on to the cat
  met, which is as it was, Done and Post included. With Reduce Motion:
  no turn, no stars, no spring, the same words fading in. It is dark in
  both looks, as the camera is. **A cat met before** gets the smaller
  touch: the cat met's toast says "Met again · 3×" (the count with this
  meeting; VoiceOver "Met again, 3 times"), its paw bounces once with a
  light tap; and a badge that meeting earns (Cat Whisperer, a tenth
  different day with one cat) comes as a second toast. **How the phone
  knows it is the first time** (`CollectionMemory`): the pick goes only
  with Done or Post and the server counts it a second or two later, so
  nothing waits for the server. Scan reads `GET /me/cats` when it opens
  (the home's camera once it is live and someone is signed in, from
  what was read ahead behind it), and the collection each time it
  shows, into the same memory; at
  "Meet" a cat that is neither in that read nor said on this phone
  since, in another encounter, is new. The same encounter's earlier
  answer ("not this cat", then the same one) does not count as before.
  "N of M" is the cats of that read the campus lists (`GET /cats`), as
  the collection counts them, and this one. The memory is the member's
  (another member signed in starts it afresh; a read made before the
  account is known is kept for them), for this launch, in
  memory only: nothing of it is written on the phone or sent.
  **Offline**: with no read since Scan opened, the phone cannot tell,
  and the cat met is as it always was, with no unlock and no "Met
  again": no party it cannot stand behind; a read from earlier in the
  launch still tells. **What a meeting earns** (`MeetingBadges`, a copy
  of `web/achievements.json`'s numbers held to it by a Linux test): a
  collection milestone this cat crosses (Meet-Cute at 1, High Five at
  5, Purrfect Ten at 10, Clowder Keeper at 25), Every Whisker at the
  last cat the campus lists, and Cat Whisperer; the names are the
  pop-up's (`AchievementsWords`). The server counts them again from the
  pick, and `GET /achievements` stays its word. **Display only**: Meet,
  Done and Post send exactly what they sent; the unlock reads only the
  collection. A new cat (a proposal), a flow resumed at a launch and a
  new post from "+" play nothing, and the home's camera starts each
  scan with no meeting. **For any screen**: `UnlockView` takes
  an `Unlock` (the cat, its cover, the counts and the badges) and a
  "done", so another camera can play its own moment. The stand-in's
  member met Mitzi alone: Shachor, the model's first, unlocks "2 of 3
  collected"; Mitzi says "Met again · 3×". Pictured in a launch of its
  own (`unlockLaunch`, `unlock-light`, `met-again-dark`, ...); Scan a
  cat's walk taps the unlock away at once, so the retry it reads next
  is still on screen. The trail says "unlock: shown, 1 earned",
  "unlock: closed", "unlock: met again" and "unlock: an achievement",
  never which cat.
- **The name poll on a cat's page** (`NamePoll.swift`, the web app's
  `web/social/poll.js` and its `poll.*` words; drawn to the v4 design,
  §7, #231), under the feeding card: `GET /cats/{catId}/names`, "Name
  poll" and the count of votes, the options as 48 pt rows, most votes
  first, the member's choice orange with a check, the others grey, each
  with its share of the votes only once the member has a vote in the
  poll (no share before, so the count does not sway the vote, and none
  for their own name "Being checked"), and "Suggest a name", a large
  glass button that asks for the name in the system's alert (24
  characters as the server counts them; the name is sent half a second
  after the alert is down, so the terms' dialog that may follow is
  shown). VoiceOver still hears each option's votes and "LEADING". **The
  poll is hidden once the cat has its final name**, the one the people
  who look after the cats set (`locked`). A tap on an option moves the
  member's vote (`PUT …/vote`), a tap on their choice takes it back
  (`DELETE …/vote`), and "Suggest" sends the name with runs of spaces
  made one (`POST …/names`); **each answer is the poll as it now is, and
  only that is drawn**: nothing is counted on the phone first. The poll's answer is
  also the newest word on the cat's name, as in the web app. The terms come first for a vote or a
  suggestion, as for a like ("Cancel" sends nothing, `terms_required`
  asks once more); taking a vote back asks nothing, as the API. A
  refusal is said in the web app's words, never its code: `not_accepted`
  "That name was not accepted.", `try_again` (or `gone`) reads the poll
  again and says "The poll just changed. Try again.", `rate_limited`
  "That's enough for now. Try again later.". The stand-in's Mitzi has
  three options (her name leading, "Pilpel", and the member's own
  "Ptitim" being checked); it records "vote key", "vote key from old",
  "unvote key" and "suggest Name, new" (or "merged into key"), and a UI
  test reads them in App info. The trail says "poll: voted", "poll:
  vote taken back", "poll: suggested, being checked" (or "merged"), and
  "poll: vote refused (409)", never a name, a key or a cat.

- **Social** (`SocialView.swift`; `docs/ui-v4-spec.md`, §4, §10, §11),
  the third tab's first page, read again each time it shows and pulled
  to refresh. **The member's bar** (`.safeAreaInset(edge: .top)`, the
  navigation bar hidden, no search; the owner, 2026-12-02: the pill was
  too high, out of proportion, and looked past the screen's edges): the
  tab bar's own regular glass capsule, across the screen less the tab
  bar's side margins (`SocialBar.margin`, 20 pt), a little taller than
  the tab bar (64 pt), and 12 pt under the status bar and the Dynamic
  Island; the photo (44), the name, "N cats met" (`GET /me`'s
  `catsMet`) and a chevron at the far end; the whole of it pushes
  Profile. Scrolling down folds it to one line (48 pt, the photo 32, the
  cats met gone), and scrolling up opens it again (`BarFold`, Feed's
  rule, with the design's spring): a shrink in height, never in width,
  and the room it takes on the page stays, so nothing under it jumps.
  Its measures are one place (`SocialBar`), drawn to match the tab bar
  on the reference iPhone 17 Pro; the type in it follows Dynamic Type,
  and the bar grows with it. Nothing of friends: no add-friends circle.
  **The achievements card**, while `flags.achievements` is on: regular glass
  with nothing behind it (the orange glow went, the owner, 2026-12-02;
  never a blur), the trophy and
  "1,240 points", "Level 4" and its bar, the badges earned; VoiceOver
  and the walk read the web card's "120 points · 2 badges". A tap opens
  **the pop-up** (`AchievementsView.swift`): the screen dimmed by 45 %
  and a clear-glass island (`.glassEffect(.clear, in: .rect(cornerRadius:
  34))`), frosted inside with the system's `.regularMaterial` so Social
  does not show through its words, growing out of the card's place (a spring; a 0.2 s cross-fade
  with Reduce Motion), as tall as what it holds and scrolled only when
  that does not fit. Closed by a tap outside, a swipe down on its top or
  its `xmark`. **The global top** ("Top"; `GET /top`, `TopModel`): every
  member with points, most first, in one card of content (solid, never
  glass), a hairline between rows: the rank (the first orange; people
  with the same points share it, 1, 2, 2, 4), the face (40), the name,
  and the points with a small orange trophy, the card's own sign for
  points. The member's own row is tinted orange 12 % with their name
  orange; when they are not among the fifty the server sends, their row
  comes under the list after a gap, with their place ("–" while they
  have no points). VoiceOver reads "1. Second Tester, 410 points", the
  member as "You". A row pushes that person's page (the member's own
  row, their own page). Someone blocked from their page leaves it at
  once, and an unblock reads it again (`People`). Loading is the
  system's spinner; a read that fails says "Something went wrong: …",
  and pulling down reads again. **My posts**: the count and a
  three-column grid of each post's first photo (`GET /me/posts`); a tap
  opens My posts. The stand-in's top is Second Tester (410), First
  Tester (265), the member and Third Tester sharing third (120), and
  Fourth Tester (40), recorded as "top"; the trail says "top: 5
  people", "social: opened a person", "social: opened own page" and
  "api: top 200 in … ms", never a name or an id. The walk keeps
  `social-light` and `social-dark`, and the top's own launch
  (`testSocialTopIn…`) keeps the top, the bar folded, a person's page,
  its menu, the block's confirmation, the page of one who left, and the
  member under the top (`-topBelow`).
- **Profile** (`ProfileView.swift`, `MyPostsView.swift`; the web app's
  `Profile`, `TextRow` and `MyPosts` in `web/social/home.js`, and their
  words; `docs/ui-v4-spec.md`, §16a), pushed from Social's pill, the tab
  bar still there. An inset-grouped `List`: the photo, 104 pt, with a
  pencil on a glass circle, its menu as before; the display name as a
  large title and "@username" under it, each a `TextField` typed in
  place (a tap edits it), sent at "done" or when the field is left,
  cleaned as the web app does (runs of spaces as one), nothing sent
  when nothing changed; one field finished while the other is on its
  way is sent when that one is answered, never dropped. Then the
  counters in two equal columns: **Cats** (`catsMet`) and **Posts**
  (opens My posts), the second read each time the page shows ("–" until
  it comes). **Cats met ›**:
  round photos with names, the cats of the member's own posts once each,
  the last "+N" for the rest of `catsMet`; the header opens a page not
  designed yet. My proposals, then My cases while the account has cases,
  and the volunteers' switch (H7). **The settings**, each with the system's coloured
  tile: Language "English" and Appearance (the phone's, "System"), each a
  page not designed yet; Privacy, whose page has Blocked people; App
  info. Then Sign out, and Delete account, last and destructive. The
  design's phone number and "Find friends from contacts" went with
  friends (2026-12-02). **The name
  and the username ask for the terms first**, as every write
  (`terms_required` all the same asks once more). The answer is `GET
  /me`'s and is the session's at once (`Session.update`). A new name is
  the member's at once, and while `namePending` the row says "Others see
  your new name once it has been checked.". A refusal is said under its
  field in the web app's words, never its code: `name_taken` "That
  username is taken. Try another.", `bad_username` the rule,
  `rate_limited` the day's limit, anything else the server's sentence.
  A name refused is put back as it was; a username refused stays as
  typed, and leaving the field with it does not send it again. **My
  posts** (`GET /me/posts`) is read each time it opens, on Home's
  `PostCard` through `FeedModel` (`Source.mine`) and `postActions`, so
  Delete is in each card's menu as in the feed; a post's state is said
  in words when it is not public (`Post.stateWords`: "Being checked",
  "Not published", or "Waiting for an admin to confirm the new cat"
  while the new cat it names is not confirmed). Loading, "You haven't
  posted yet.", and "Your posts could not be loaded." with Try again.
  **Delete account** asks with the system's alert and D14's sentence
  ("Your posts, badges, points and friends will be removed for good.",
  and that the cat photos stay with nothing left that points to the
  person). It asks no terms (the API needs none); Cancel sends nothing.
  Confirmed, it sends `DELETE /me` with `{"confirm": "delete"}`; on
  `{"deleting": true}` the app forgets its tokens, drops the upload
  queue and the kept flow (`Outbox.dropEverything`), and brings the
  camera back with the sign-in sheet saying "Your account is being
  deleted.". **Any call
  answered 403 `gone`** (the account is being deleted, from this phone
  or another) ends the session the same way (`Gate.onGone`), as a 401
  ends a sign-in; a 404 `gone` is a thing not there and ends nothing.
  The stand-in takes a new name (recorded "rename"), refuses the other
  made-up members' usernames ("username name_taken") and records
  "delete me confirm delete"; the walk reads them in App info, Cancel
  first. The trail says "profile: name saved", "profile: username
  refused (name_taken)", "account: delete asked", "account: delete
  cancelled", "account: deleting", never a name, a username or an id.
  The name and the username were declared in the privacy manifest with
  the account, so it gains no line.
- **The profile photo** (`ProfileView.swift`, `Avatar.swift`; the web
  app's `web/social/avatar.js`, its `Profile` and its `profile.photo*`
  words). The photo at the top of Profile is a system `Menu` ("Profile
  photo"), in the web app's order and words: "Take photo", which opens
  the system camera (`CameraView` in `Camera.swift`), the
  front one first when the phone has one, and asks for nothing the scan
  has not asked (the one camera sentence in the project's keys); "Choose
  from library", which opens the system's `PhotosPicker` (images only;
  it asks the phone for nothing); and "Remove photo" when there is one.
  On a phone with no camera (the simulator) "Take photo" is not offered,
  unless the app runs with drawn photos; cancelling the camera changes
  nothing. A picture taken goes exactly the way a chosen one goes: it
  is written as a file off the screen's thread and made ready as
  below. **The picture is made ready on the phone**, as the web
  app does, with Core Graphics and ImageIO alone: read upright and no
  larger than needed, cut to a centred square, drawn anew at 512 px at
  most, and written as a JPEG at the web app's qualities until it is
  200,000 bytes or less (smaller sides, down to 128, if none fits). Any
  APP1 (EXIF, XMP) or APP13 (IPTC) segment ImageIO writes of its own is
  taken out, and the file is checked the way the server checks it
  (`jpeg_problem` in src/common/media.py) before it goes. A picture the
  phone cannot open or make small enough says "That picture could not
  be used. Try another one." and sends nothing. **Then three calls**,
  the terms first as every write: `POST /me/avatar` (an id and a
  presigned upload), the bytes to it (twenty seconds, as every call),
  and `POST /me/avatar/{avatarId}/complete`, whose answer is `GET /me`'s
  and the session's at once; the profile says "Photo saved", and while `avatarPending` the photo is the new
  one and the web app's sentence says others see it once it has been
  checked. A refusal (`bad_photo`, the five-a-day `rate_limited`) is
  said in the web app's words and the photo shown stays the one from
  before; a failure to reach the server or storage says why and keeps
  the picture for "Try again", which reuses the upload already started
  rather than spend another of the day's five. **"Remove photo"** asks
  with the system's alert, asks no terms (the API needs none) and sends
  `DELETE /me/avatar`; the profile says "Photo removed". Under
  `-uiTesting` there is no picker and no camera: "Take photo" and
  "Choose from library" each hand the screen a drawn picture of 1200 by
  900 with made-up EXIF, TIFF and GPS in it (`DrawnPhotos.cameraFile`).
  The walk takes the first with "Take photo" (`profile-photo-taken`,
  "Photo saved"), has the second, chosen from the library, refused, and
  then, in a short launch with `-noDrawn` (no drawn photos, so the
  simulator as it is), finds no "Take photo" in the menu. The stand-in records each call ("avatar
  start 1", "avatar upload 1 jpeg 143201 bytes 512x512 metadata none",
  read from the bytes themselves, "avatar complete 1", "avatar
  remove"), refuses the second picture of a launch with `bad_photo`, and
  the walk reads the record in App info. The trail says "profile
  photo: camera", "profile photo: taken" or "profile photo: camera
  cancelled", "avatar: chosen", "avatar: made ready, 143 KB", "api: avatar 200 in … ms",
  "avatar: refused (bad_photo)", "avatar: removed", never a file's
  name, an id or a place. A profile photo is a photo the person gives,
  shown with their account: the manifest's photos, declared with Scan a
  cat, and `docs/privacy-data.md` already say so, so it gains no line.
- **A person's page and blocking** (`PersonView.swift`, `People.swift`;
  the web app's `PersonPage`, `blockPerson` and `reportItem`, and their
  `person.*`, `block.*` and `report.*` words; `docs/ui-v4-spec.md`,
  §16a). `GET /users/{id}`, then `GET /users/{id}/posts` on Home's
  `PostCard` through `FeedModel` (`Source.person`), opened from a row of
  Social's top or a post's author: Profile's layout without the
  settings, the face (104), the name as a large title and the username,
  "This is you" on the member's own, and a card of the cats they found
  ("9 cats found" to VoiceOver). Nothing of friends: no "Friends since",
  nothing in common, no Remove. The bar's `ellipsis` is the system's
  menu: "Block" (the system's alert with `block.title` and the app's own
  sentence, "You will not see each other's posts or pages. They are not
  told.", since the web app's still speaks of friends; then `PUT
  /blocks/{id}`), and "Report", last and red, which opens the app's
  report sheet with `targetType: "user"` ("Report {name}"). Blocking
  asks no terms: the API needs none. Blocked, the page goes back, and
  `People` (a notification) takes their posts off every list of posts on
  screen (`PostActions`, the web app's `keptApart`) and them off Social's
  top. An answer `gone` says "This person is not here any more.". The
  stand-in records "block u-a" and "report user u-a harassment" (made-up
  ids; a post's report says no id), and the top's walk reads them in App
  info, Cancel first. The trail says "block: cancelled", "block: sent",
  "report: sent (user)", "person: opened", "person: gone", never a name,
  a username or an id. Whom a person blocked is the privacy manifest's
  Contacts.
- **Blocked people** (`BlockedView.swift`; the web app's `Blocked` in
  `web/social/friends.js`, and its `block.listTitle`, `listLead`,
  `unblock`, `lifted`, `none` and `failed`, held word for word by a
  Linux test). A "Blocked people" row on Profile's Privacy page opens a
  system `List`, which reads `GET /blocks` each time it opens: the lead
  sentence, then a row per person in the server's order (newest first),
  their face or initial, name and `@username`, and Unblock. **A row is
  not a link**: while the block stands the server answers `gone` for
  them. Unblock sends `DELETE /blocks/{userId}` (no terms: the API needs
  none); once the server has it the row goes and the page says "{name}
  is unblocked", and `People` tells the rest of the app (`.unblocked`):
  every list of posts on screen and Social's top read again, and a
  list out of sight reads again when it next shows (`People.unblocks`,
  `FeedModel.catchUpUnblocks`), as the web app drops them from
  `keptApart`. An unblock that fails says why ("Something went wrong: …") and the row
  stays. "You have not blocked anyone." when nobody is; "The list could
  not be loaded." with Try again; loading. A person with no id, or with
  neither a name nor a username, is skipped (`Read.blocks`). The
  stand-in keeps whom the member blocked, newest first, and records
  "list blocks" and "unblock u-b"; the walk, a launch and a test pair of
  their own (`testBlockedAndFeedingIn…`), blocks Second Tester from their page
  (opened from their post in the feed), finds them in the list, unblocks
  them and finds their post in the feed again. The trail says "blocked:
  opened", "blocked: 1 listed", "blocked: not loaded (503)", "block:
  lifted", "block: lift failed (503)", "api: blocks 200 in … ms" and
  "api: unblock 200 in … ms", never a name or an id. Whom a person
  blocked is the privacy manifest's Contacts: it gains nothing.
- **Achievements** (`AchievementsView.swift`; the web app's
  `AchievementsCard` and `AchievementsSheet` in
  `web/social/achievements.js`, and its `ach.*`, `level.*`, `badge.*`
  and `rule.*` words; `docs/ui-v4-spec.md`, §11). Social's card, while
  `GET /me`'s `flags.achievements` is on (`Me.achievements`), says the
  points, the level and the badges earned once `GET /achievements` has
  answered (read each time Social shows) and opens the pop-up whether
  or not it has. **The pop-up** reads `GET /achievements` each time it
  opens and draws only what the server
  sent, counting nothing: the points ("120 social points"), "Level 2 ·
  Cat Spotter" with the six level names, a `ProgressView` from the
  level's start to the next with "80 to Level 3", or full with "The top
  level" when `next` is null; three tiles, cats met, cats fed when the
  server sends `counters.catsFed` (the `feeding` flag) and encounters
  when it does not, and posts; the badges in the server's order in a
  `LazyVGrid`, earned on a disc of the tint with the badge's symbol,
  locked dashed with a lock, "{earned} of {count}" above them, and a
  tap on one puts its sentence under them ("Earned. …", "Not yet. …",
  the `badge.*.how` words); and **Earn**, a tile for each rule of
  `rules`, two to a row, its symbol, name and "+N" only (the server
  sends two today, post and, with feeding on, feed: two tiles, not the
  design's four, until it sends more).
  **A badge or a rule whose id this app does not know is left out**,
  and counts in neither "of" nor the row: the ids and words are a copy
  in `AchievementsWords`, held to `web/i18n/en.json` and
  `web/achievements.json` by a Linux test, so a badge added on the
  server's side fails it until it is added here. A level past the six
  is said by its number. A field the server left out reads as a zero,
  an empty list or no level (`Read.achievements`), never a crash.
  Since 2026-12-08 the server sends the collection's badges after the
  others (Meet-Cute, High Five, Purrfect Ten, Clowder Keeper, Every
  Whisker; heart, raised hand, 10, paw and crown), and this app knows
  them. Loading, and "Your achievements could not be loaded." with Try again. The stand-in's member is part-way through level 2
  (120 points), two badges earned and four locked, no feeding, and
  sends a badge (`critic`) and a rule (`grade`) the app does not know;
  it records "achievements" (or "achievements 503"). The pop-up's steps
  are a launch of their own (`achievementsLaunch`, `testAchievementsIn…`),
  closed by its `xmark`, then opened again and closed by a swipe down;
  the failure is another launch (`achievementsFailed`). The trail says "achievements: opened",
  "achievements: shown", "achievements: not loaded (503)" and "api:
  achievements 200 in … ms", never a number of points. The page reads
  the member's own counters and sends nothing: the privacy manifest
  gains no line.
- **"I fed this cat", on a cat's page** (`FeedingView.swift`; the web
  app's `FedCard` and `FeedingSheet` in `web/social/feeding.js`, and its
  `fed.*` words, held to `web/i18n/en.json` by a Linux test). While `GET
  /me`'s `flags.feeding` is on (`Me.feeding`), a card after what is said
  of the cat and before the name poll, as in the web app: "Last fed
  {when}" from the cat's `lastFedAt` ("Last fed just now" in the first
  minute, "No feeding logged yet" with none), "Logged by people using
  the app" under a time, and the button "I fed this cat". It is the
  app's own, not in the v4 design (the owner: what the app has and the
  design lacks is added), so it sits under About drawn as the design's
  content is: solid, with a large glass button (#231). With the flag
  off there is nothing of it at all. **The sheet** is the system's own
  (`Form`, Cancel and "Log feeding" in its toolbar), titled "You fed
  {name}?", with the lead and "Where? · optional": the campus's feeding
  spots, those of the cat's own place first, then the rest in the file's
  order (`Campus.spots(near:)`), at most one chosen, a second tap taking
  it back; no spots known, no "Where?". The spots are `Campus.
  feedingSpots`, a copy of `feedingSpots` in `web/regions.json` held to
  it by a Linux test, as the places are. **Sending**: the terms first,
  in the sheet's own dialog; then `POST /cats/{catId}/feedings` with
  `{feedingId, spotId?}`, the `feedingId` a ULID made once when the sheet
  opens, so a retry is the same feeding. On the answer the sheet closes,
  the card shows the new `lastFedAt` and the page says "Thanks! {name}'s
  feeding is logged." under the button, as the web app's toast. **A
  refusal** is said in the sheet, which stays, and the card changes
  nothing: `too_soon` "You logged a feeding for this cat a short while
  ago.", `rate_limited` "That's enough feedings logged for today.",
  anything else "Something went wrong: …". Achievements need nothing
  new: the page shows "Cats fed" when the server sends it and reads
  again each time it opens. The stand-in's Mitzi was fed three hours
  ago, Shachor an hour ago and answers `too_soon`, the cat with no name
  never; it records "feeding c1 at library-steps", made-up ids only.
  The walk pictures the card (`cat`); the Blocked pair
  (`testBlockedAndFeedingIn…`), in launches after its own, pictures the sheet with a spot chosen (`feeding`), the page after
  (`cat-fed`) and the refusal (`feeding-too-soon`), then opens a cat's
  page under `-feedingOff` and finds no card. The trail says "feeding:
  logged", "feeding: refused (too_soon)", "api: feeding 200 in … ms" and
  "api: feeding refused (too_soon)", never who, which cat or which spot.
  A feeding is Other User Content, already in the privacy manifest: it
  gains no line.
- **My proposals** (`MyProposalsView.swift`; `GET /me/proposals`, B6
  of `docs/app-plan/08-milestones.md`). The web app has no such page:
  its words are the planner's draft (#180), all in `MyProposalsWords`,
  so the owner changes them in one edit. A "My proposals" row in
  Profile, under Cats met (one place only: Scan a cat has none), opens
  a system `List` that reads the list each time it opens, newest first
  as the server sends it; coming back from a cat it opened does not
  read it again (`.task` runs on every appearance, so it is guarded),
  and a pull does. A row: the name idea, or "No name idea"; "Sent
  {when}" and the place when `regionId` is one of `Campus.places`
  (never the raw id); and what became of it by `status`: `open`
  "Waiting for an admin to look", `approved` "Added as a new cat",
  `merged` "It is a cat we already know", `rejected` "Not added". **A
  status this app does not know draws the row with no status line**,
  never the word; `Proposal.statuses` is held to `STATUSES` in
  `src/common/proposals.py` by a Linux test, so a status added on the
  server is red until it has words here. An approved or merged one with
  a `catId` opens that cat's page (`CatView`) and names the cat: the
  page reads `GET /cats` once for the names when a row has a cat (no
  cache of cats is shared between screens yet), and a failure of that
  read leaves the names out and nothing else. Other rows open nothing.
  "You have not added a new cat yet. Scan a cat that isn't here to add
  one." when there are none; "Your proposals could not be loaded." with
  Try again; loading; pull to refresh. A field left out is drawn with
  what there is (`Read.proposals`): one with no id is known by its place
  in the list. The stand-in answers the proposals made in the run, then
  one of each status (the approved one became the cat with no name, the
  merged one is Shachor, the rejected one's place is an id the app does
  not know) and one with a status it does not know and nothing else; it
  records "my proposals". A launch after Scan a cat's pictures the list
  (`my-proposals`) and the cat opened from the approved one
  (`cat-from-proposal`); another, under `-noProposals`, pictures
  `my-proposals-none`. The trail says "my
  proposals: opened", "my proposals: 5 listed", "my proposals: opened a
  cat", "my proposals: not loaded (503)" and "api: my proposals 200 in …
  ms", never a name idea, a place or an id. The page reads what the
  member already sent: the privacy manifest gains no line.
- **The map** (`CampusMap.swift`, `MapView.swift`; #188, the owner's
  answer in #181; the v4 design, §9a, #231). Apple's map (MapKit),
  pushed on the stack of a cat's page from its map circle (or, in Scan,
  from the cat met), with that cat chosen: muted, no points of interest
  and none of its controls (`.mapControlVisibility(.hidden)`; its
  attribution and Legal link stay). **Habitats**: each place of
  `Campus.regions` (the copy of `web/regions.json`, held to its `lat`,
  `lon`, `radiusM` and `placeholder` by a Linux test) where a cat lives
  glows at its middle, three `MapCircle`s of 45, 30 and 16 m and
  falling strength, strong for the chosen cat's, faint for the rest;
  never a point of a cat's own, never a place's name. **Markers**: each
  cat with a cover is its photo in a circle, alone at its place's middle
  or with the others of its place on a ring of 22 m around it; the
  chosen one 58 pt with a 3 pt orange ring, the others 34 pt with a
  white ring, at 70 % while another is chosen. The map's own selection
  (`Map(selection:)`, the markers tagged): a marker tapped chooses its
  cat, the empty map tapped chooses none. Which cats live where is each
  cat's `regionId` from `GET /cats`, read when the map opens: the
  gallery's call, no new one; a cat whose place is none of the copy's
  has no marker. **The bar**: back, the filter pill "🐱 Mitzi ✕" while
  a cat is chosen (✕ shows every cat alike) and the locate-me circle
  (`location.fill`), which asks for the phone's place (when in use, the
  sentence Scan already asks with; nothing new in the project or the
  privacy manifest) only when tapped, and then shows the system's blue
  dot and moves the map to it: nothing of it is kept or sent. **The
  card**, glass, at the bottom while a cat is chosen: its photo, its
  name, "Seen 2 hr. ago" when the server sent a time, and a chevron;
  it opens the cat's page, which has no map circle (the map is in the
  stack already); another marker swaps it with the design's spring.
  While the cats load, a spinner; a failure, "The cats could not be
  loaded." with why and Try again. One quiet line, "These places are
  stand-ins until the real ones are set." (the planner's draft), while
  `Campus.placeholder`. The words are the web app's (`map.title`,
  `cat.showOnMap`) where it has them, all in `MapWords`. The walk, a
  launch after the feeding's in the Blocked pair (`mapLaunch`), opens
  the map from Mitzi's page and pictures her chosen (`map`), Shachor's
  marker swapping the card (`map-other`) and every cat after ✕
  (`map-every-cat`), then opens Mitzi from her card; it does not tap
  locate-me, whose system question would stay over the walk. It
  asserts on what the app draws over the map, never on the tiles, and
  the map's pictures are held to their look a little more loosely (a
  blank map is grey). The trail says "map: opened", "map: a cat",
  "map: every cat", "map: located" and "map: opened a cat", never which
  place or cat.

- **Cases, the reporter's side** (`Cases.swift`; #201, H2 of
  `docs/app-plan/09-cases.md`, against the routes of
  `docs/app-plan/04-api.md`, "Cases"). **Only while `GET /me` says
  `cases.member`** (`Me.mayOpenCase`: the flag is on and the member's
  cases are not stopped for false reports, CA8): for anyone else there is no line
  and no row, and the walk's `-casesOff` launch holds that. The web app
  has no such screens: every word is the planner's draft, in
  `CasesWords`, so one edit changes it and the coming design restyles
  the screens without hunting for words. **The line**: on the cat met
  in Scan, under the upload line, one quiet borderless button,
  "Does this cat look hurt or sick?": no alert, no badge, nothing to
  dismiss. **The form** is a sheet a swipe does not close (Cancel does),
  with its own terms' dialog. It reads `GET /cases/info` first: not
  ready, "Cases cannot be opened right now." and nothing to send; ready,
  that this is not an emergency service, and "Call {number}" with who
  answers under it, which opens `tel:` through the system (`openURL`:
  no `Info.plist` key, no project change). Then the encounter's photos,
  the first six chosen (a tap leaves one out, never the last); what is
  wrong (`CatCase.kinds`, several); a note of up to 280 as the server
  counts; how urgent and whether the member can stay, one each; and the
  cat, when the flow ended with a cat chosen ("Post" sent its pick).
  "Send" is enabled once every needed answer is given. **Sending**: the
  terms first; then `Outbox.openCase` queues `POST /cases` behind the
  encounter's photos, with the `caseId` made when the form opened
  (`CaseDraft`), so a retry is the same case. The queue sends it after
  the pass's photos once the encounter exists, keeps the encounter (and
  the case, across launches) until it goes, tries `uploading` (425) and
  a lost signal again with no tap, and takes a refusal for good
  (`not_ready`, `rate_limited`, anything else) out of the queue; the
  form, still up, says it in words ("Cases cannot be opened right
  now.", "You have opened three cases today.", "It was not sent: …")
  and stays. Sent, the sheet shows the case's page, "Sent. A person
  has not looked yet.", and "Done". **My cases**, a row under My
  proposals in Profile, reads `GET /cases/mine` each time it
  shows: newest first, what is wrong, "Opened {when}", the status in
  words ("Sent", "Seen by a person", "Someone is going", "Closed"); "You
  have not opened a case." when there are none, "Your cases could not
  be loaded." with Try again. **A case's page** (since H7 the Emergency
  case page, below; as first built: `GET
  /cases/{caseId}`, each time it opens and on a pull): the four steps,
  each marked with its time when the server's `history` has it; while
  `sent`, "A person has not looked yet." and the number to call; when
  closed, how it ended (`vet` … `false_report`); what was reported, the
  photos, and the cat, which opens its page. **A status or an outcome
  this app does not know shows nothing**, never the word; a field left
  out is drawn as nothing (`Read.catCase`), and a case with no id is
  skipped. A Linux test holds `CatCase.kinds`, `urgencies`, `stays` and
  `steps` to `src/common/cases.py`. The stand-in's member is in the
  circle with a made-up number ("050-000-0000", "The made-up campus cat
  line"); it has one case in each status (the closed one taken to a
  vet) and one with a status and an outcome the app does not know, and
  records "case info", "case 1 kinds hurt urgency now stay stay cat c1
  photos 1 no-note" (or `not_ready`, `uploading`, `rate_limited` past
  three), "my cases" and "case page". The walk (`testCasesIn…`) sends a
  case from an encounter posted as Mitzi and finds it first in My cases
  (`met-case-line`, `case-form`, `case-sent`, `my-cases`,
  `case-closed`), opens the form with no number and My cases with none
  (`case-form-not-ready`, `my-cases-none`), and finds neither line nor
  row under `-casesOff`. The trail says "case: form opened", "case:
  queued", "upload: a case queued", "upload: case 200", "case: sent",
  "case: refused (not_ready)", "api: case 200 in … ms", "my cases: 6
  listed", never a kind, the note, the number, a cat or an id. A case
  sends photos and words the person wrote, kinds the privacy manifest
  already declares: it gains no line.

- **Cases: where the cat is, "nobody has looked yet", and a case on its
  own** (#221; CA3 and CA4 of `docs/app-plan/09-cases.md`). **The
  place:** the form listens for the phone's place while it is open
  (`Places.exact`: as exact as the phone gives it, an accuracy above 0
  and at most 5000 m, never the photos' rounded `Fix`) and says, under
  the number to call, "Your exact location is sent with this case, for
  the people who come to help. It is rounded when the case is closed.",
  or after ten seconds with none "No location: describe where the cat
  is in the note." "Send" reads it once more and the case carries
  `place: {lat, lon, accuracyM}`, or none (`CaseBody.place`). It is
  kept in the queue's index with the case, as the photos' places are.
  The reporter's pages never read a case's `place` (the server never
  sends it to them): a Linux test holds that. **A responder's page**
  (until H7, which shows the place on the Emergency case page whenever
  the server sends it) showed it under who reported it (`CasePlaceSection`): a small map of
  the system's (`CaseMap`, in `MapView.swift`, the one file that draws
  with MapKit) with a pin and the accuracy as a circle, "Within about
  {n} m", and "Open in Maps", which hands the place to Apple's Maps by
  its address (`maps.apple.com`); a closed case's rounded place, no
  circle, "Approximate: rounded to about 100 m when the case was
  closed."; none, "No location was sent." **Nobody has looked yet:**
  `waiting` (`{since, overdue}`, `CatCase.waiting`). Overdue, the
  reporter's page says "No one has looked at this case yet." above
  everything, then "If the cat needs help now, call:" and the number
  (a tap dials), instead of the quiet line; My cases says it at its top
  with the number, and on the case's row. The responders' list marks
  an overdue case "Waiting over two hours" and keeps the server's
  order. Nothing says help is coming. **A case on its own:** for the
  circle, Scan's camera has a red glass "A cat needs help" circle while
  no photo is taken. It keeps the same camera (no gallery for it); a
  line says "Photos of the cat that needs help. Then the case form."
  and "Ready" becomes a red "Next", which sends the photos as an
  encounter through the queue in the same write order (`Outbox.send(…,
  alone: true)`, its flow `ScanFlow.alone`) and opens the case form
  straight away, with no cat. "Which cat is it?" is never asked; no
  pick, no proposal and no post are made, and closing the form ends
  Scan. A case from the cat met names that cat. The stand-in computes `waiting` from its
  clock (CA4, three hours old, is overdue; CB3, one hour, not), gives
  CB3 an exact place, CB2 none and the closed CB1 one it rounds,
  strips the place from the reporter's view, and records "case 1
  place" or "case 1 no place", never where; `-noPlace` is a phone
  that never knows where it is. The walk, in launches of the existing
  tests: the cases' finds the location line on `case-form`, and a
  fourth launch opens a case on its own (`camera-with-case-entry`,
  `case-form-alone`), finds it in My cases and opens CA4
  (`case-overdue`); `-casesOff` finds no "A cat needs help". The
  responders' marks CA4 overdue in `cases-open`, finds CB2's "No
  location was sent." (`case-responder-no-place`), and a fourth launch
  opens CB3 (`case-responder-place`) and the closed CB1
  (`case-closed-place`). Asserted on the page's own words, never the
  map's tiles. The trail says "case: place sent", "case: no place",
  "case: opened in Maps", "case: started on its own", never a
  coordinate. The privacy manifest already declares a case's precise
  place (`CASE#` in `scripts/privacy_table.py`): it gains no line.

- **Cases for every member: Help needed, the Emergency case page, the
  volunteers' switch** (H7 of `docs/app-plan/09-cases.md`, #245; the
  owner's reshaping of 2026-12-01, against H6's routes, #235 and #239).
  It replaces the responders' side of #209 (`CasesResponders.swift`,
  "Cases to look at", the closed list, the moves): there is no circle
  and no list of responders. **What is shown follows `GET /me`'s
  `cases.open`** (`Me.casesOpen`, the account's `cases` flag), for every
  member: Help needed and its dot, My cases and the switch. The ways to
  open a case ("Report emergency", the line after an encounter, "A cat
  needs help") follow `cases.member` (`Me.mayOpenCase`), which the server
  makes false for a member stopped for false reports (CA8): they still
  read and help, and are never sent to take photos for a case it would
  refuse. `cases.responder` is read nowhere; an admin is
  `role == admin` (`Me.isAdmin`). Help needed is above, under Feed.
  **The Emergency case page** (`CaseView.swift`; §9, `50:440`), one page
  for everyone, pushed with the tab bar: the title "Emergency case" and
  `ellipsis` with Share (the system's share of a plain sentence, the
  title and the cat, never a place or a name), Report a problem (the
  post's report sheet, `targetType: "case"`; not on one's own) and, for
  the reporter alone, Delete my case, asked once more ("Delete this
  case? It leaves everyone's list."; `DELETE /cases/{caseId}`), which
  goes back where the page came from. Then the tag and "Open · 12 min"
  (how it ended once closed); the title; a non-interactive map of the
  system's (`CaseMap`) with a red pin and a glass "Open in Maps" when the
  case carries `place`, nothing when it does not (today the server sends
  it to admins alone; the page is right both ways); "Possibly {cat} ›";
  the note; the photos the reporter sent; **the updates**, a coloured
  dot, a sentence and the time when the server has one: "Seen", "{name}
  is on the way" for each person going, "{name} says the cat is OK",
  "Closed: {how it ended}"; then the messages in order ("You", "The
  reporter", or the writer's name), with the field while it is open, as
  #209 built it. **Pinned at the bottom** (`.safeAreaInset(edge:
  .bottom)`, a soft scroll edge): "I can help" (red, prominent glass;
  "I'm going" once said, a tap takes it back) and "The cat is OK"
  (`PUT /cases/{caseId}/ok`; "You said the cat is OK", a tap takes it
  back), and "1 of 2 people say the cat is OK" (`CatCase.oksToClose`,
  the server's `OKS_TO_CLOSE`). Neither on one's own case, where the
  page says where it stands instead ("Sent. A person has not looked
  yet." with the number, "Seen by a person", "Someone is going", how it
  ended) and, while `waiting.overdue`, "No one has looked at this case
  yet." with the number to call. **An admin** also has "Close…", the
  outcomes with "The cat is OK" first (`PUT /cases/{caseId}/status`).
  Every action asks for the terms first. 409 `closed` reads the case
  again and says "This case is closed."; a case that is gone (404) says
  "This case was deleted." and goes back. Left out: the design's camera
  button and its blurred "Photos from helpers" (helpers' photos have no
  route yet). **The volunteers' switch** in Profile, while `cases.open`:
  "Tell me about cats that need help" (`cases.alerts`, written with
  `PATCH /me {caseAlerts}`; a failure puts it back and says so), and
  under it "One notification for each new case. Notifications on this
  phone are not set up yet." (the second sentence until N2). Profile's
  §16a has no cases row: My cases stays one row, open and closed alike;
  "Cases to look at" is gone. The stand-in: every member reads every
  open case; Second Tester is on the way to the member's CA2 and already
  says CB2's cat is OK, so the member's OK is the second and closes it;
  the first other reader of a sent case makes it seen; `-admin` reads
  who reported it, who made each step, and the places (CB3 has one, CB2
  none); it records "case going CB3 on", "case ok CB2 on", "case ok CB2
  closed", "case delete CA4", "case status CB2 closed vet", "report case
  spam", "case alerts on". The walk (`testEmergencyCaseIn…`, in place of
  `testRespondersIn…`, five launches each): CB3's page, "I can help" and
  "Test Member is on the way" (`case-page`, `case-going`), Report a
  problem; CB2 closed by the second OK (`case-ok-closed`); CA3's
  messages (`case-messages`); CA4, overdue, deleted by its reporter
  (`case-overdue-page`, `case-delete-ask`); as an admin, the page with
  a place and without one (`case-place`, `case-no-place`) and Close…
  (`case-close-ask`, `case-closed-admin`); "No one needs help right
  now." (`home-help-none`); the switch on, and on again after Profile
  is opened again (`profile-case-alerts`). The trail says "cases: help
  needed", "case: opened", "case: going", "case: ok said", "case:
  deleted", "case: reported", "case: message sent", "profile: case
  alerts on", and the API's "api: case going 200 in … ms", "api: case
  ok 200 in … ms": never a name, a note or a place. A Linux test holds
  the outcomes, the number of OKs that close a case and the report's
  `targetType` to `src/common/cases.py` and `src/common/reports.py`,
  matched by name. No new kind of data leaves the phone: the privacy
  manifest gains no line.

## Not here yet

In the feed: a page with the full terms (the
dialog has their short text). In Scan a cat: a guess for an encounter
kept from before a launch (its vectors are in memory only), video, and
uploading while the app is closed. In Profile: the pages of Language and
Appearance and the notification settings (the app follows the phone's),
and the full list of cats met. On Social: a top of this month beside the
top of all time. Then a string catalog for the four languages. Each is
its own issue, in the plan's order.
