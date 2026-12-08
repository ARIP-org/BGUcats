# BGU Cats — UI v4 build spec (SwiftUI, iOS 26+)

> For the builder agent. Put this file in the repo at `docs/ui-v4-spec.md`. It replaces the v2 and v3 specs.
> Work in the order of §17, up to three of its tasks to a pull request when
> they belong together (CLAUDE.md, "Workflow": one issue is a feature of up
> to three parts, the owner's rule of 2026-11-30, which wins over this
> file's "one task per PR"). Every PR needs the evidence listed in §18.

> Added to the repository on 2026-12-01 from the owner's file, as it asks.
> The people in its examples are the UI tests' made-up ones (`StandInBackend`):
> the repository is public, so no real person's name is written here.
> Agents with no Figma access work from the words here and from the issues,
> which describe each frame.

## 0. Sources of truth

> **The camera is home** (the owner, 2026-12-08, after the design was
> drawn): "I want the camera open when the application opens. The first
> thing people see is the camera, and it has to be very fast: no loading
> screen." The basic loop is Pokémon Go's, for cats: collect the cats
> not met yet. The feed, the likes and the gallery stay, a tap away. The
> design's frames are unchanged; §3 and §12 say where the shell differs
> from them.

Figma file: https://www.figma.com/design/3Z8N1eKduSwGDCZxqSB9Lp — page **"v4 — minimal"**.
Read frames with the Figma MCP (`get_screenshot` / `get_design_context`). Exact sizes and spacing come from Figma; this file says what things do.

| Screen | Node |
|---|---|
| Feed | `50:293` |
| Feed — scrolling (bars collapsed) | `50:301` |
| Feed — Help needed | `50:310` |
| Cats gallery | `50:318` |
| Cat profile (tall frame = full scroll) | `50:345` |
| Cat profile — Grade popover | `54:1063` |
| Emergency case | `50:440` |
| Social | `53:971` |
| Social — Achievements | `53:1153` |
| Scan — camera | `50:499` |
| Scan — which cat? | `50:523` |
| Scan — you met Simba | `54:1185` |
| Scan — browse all cats | `55:1161` |
| Scan — new cat | `55:1221` |
| New post | `50:558` |
| Cats gallery — sort menu | `57:1230` |
| Map — Simba (from cat profile) | `58:1289` |
| Profile | `59:1338` |
| Friends (removed, §16b) | `60:1380` |
| Add friends (removed, §16c) | `60:1575` |

Components (on page "v3 — all screens" and "v2 — Reddit-style"): Top Bar `34:335`, Tab Bar minimized `34:336`, Post / Encounter `26:248`, Post / Emergency `26:274`, Post / Missing `26:327`, Cat Tile `29:529`.

- Figma glass is a **picture** of Liquid Glass. Never recreate it with blur or materials. In code, every glass surface is a system control or `.glassEffect(...)`.
- Photos in Figma are gradient placeholders. Use real photos.

## 1. Design principle: minimal

- **As little text as possible.** Every label must earn its place. If an icon, a position or a color already says it, drop the words.
- **No place names anywhere.** Campus spots have no names. Location is stored as coordinates and shown only on a map. No "Library · met 37×", no "near Building 96".
- **No counters for their own sake** ("met 42×", character counters, "from 3 photos").
- Removed on purpose — do not add back: comments, reposts, notifications, Friends/Campus feed tabs, camera modes, post visibility setting.
- Friends went altogether on 2026-12-02 (the owner: "friends are useless in this app"): no friends list, no invite, no friends' votes in the feed, no friend counters. Social is the global top of every member instead (§10).
- "Cat of the day" was on that list; the owner asked for it back on 2026-12-02, at the top of the gallery (§6).
- "met N×" stays off the gallery's tiles and a cat's page. The collection (§6, the owner's "like Pokémon Go", 2026-12-02) shows it on a met cat's card, as he asked.

## 2. Global rules

- **Native first.** System components wherever they exist (TabView, NavigationStack, toolbars, sheets, popovers, buttons, PhotosPicker, Map). They bring Apple's motion, accessibility and the user's Liquid Glass setting for free.
- **One glass language.** Every floating control (circles, search pills, the Like and GPA pills, popovers, toasts, the achievements card) uses the same regular glass: `.glassEffect(.regular.interactive(), in: …)` or `.buttonStyle(.glass)`. Clear glass only on the camera and the achievements pop-up.
- Content (posts, cards, tiles, forms) is solid `secondarySystemBackground`.
- Dark appearance is the design default; support Light through semantic colors. Tint `.orange`. Emergency `.red`, Missing `.yellow` (tags and strokes only).
- Text styles only (`.headline`, `.body`, `.subheadline`, `.footnote`…), so Dynamic Type works. SF Symbols by name.
- Text buttons inside content use `.controlSize(.large)` (50 pt). Never below 44 pt.
- Reduce Motion: replace springs with 0.2 s cross-fades.
- Reference device: iPhone 17 Pro simulator (402 × 874 pt).

## 3. App shell — the camera is home, the tabs a tap away

**The app opens on the camera** (§0, the owner, 2026-12-08), whoever is
signed in, with no loading screen: the first frame is the camera, its
session started with the app, and nothing on the way to it waits for the
account or the network. Everything else loads behind it once it is
live: the account kept from the last launch at once and read again, the
upload queue, the model, the cats, the collection, and the tabs with the
feed's first page.

The home is three layers of one screen, never rebuilt (`Home.swift`):

- **the camera** (§12), on top, with two clear-glass circles at the top
  leading: `rectangle.grid.1x2.fill` "Feed and more" → the tabs
  (`home.tabs`), and `square.grid.2x2.fill` "Collection" → the gallery
  on Collected (`home.collection`; the same symbol as Feed's circle to
  the gallery, §4);
- **the tabs**, below, as they were left;
- **the collection**, made each time it opens, its bar's leading circle
  `camera.fill` the way back (`home.camera`).

Hidden, the camera stops (and the place, live recognition and automatic
photos with it); back, it starts again, its photos as they were.
Signed out, the camera opens all the same, and a sheet over it asks for
the sign-in when something needs the account ("Sign in to collect this
cat" at Ready or a tap on the card; the tabs; the collection), then what
was asked goes on.

```swift
TabView(selection: Binding(
  get: { tab },
  set: { if $0 == .scan { camera() } else { tab = $0 } }   // Scan never becomes selected: it brings the camera back
)) {
  Tab("Feed",   systemImage: "pawprint.fill", value: .feed)   { NavigationStack { FeedView() } }
  Tab("Scan",   systemImage: "camera.fill",   value: .scan)   { Color.clear }
  Tab("Social", systemImage: "person.2.fill", value: .social) { NavigationStack { SocialView() } }
}
.tint(.orange)
.tabBarMinimizeBehavior(.onScrollDown)
.fullScreenCover(item: $scanning) { ScanView(asCase:compose:) }   // a new post ("+") and "Report emergency" only
```

**The bar grows again as soon as a page scrolls up** (the owner, on TestFlight, 2026-12-02: `.onScrollDown` alone grew it back only at the very top). The pages tell the tabs which way they scroll, and the tabs hold the bar open (`.never`) after more than 24 pt up, giving it back to `.onScrollDown` after more than 24 pt down or at the top (§4's thresholds).

**The tab bar is on every screen you navigate to** — Feed, Help needed, Gallery, Cat profile, Emergency case, Social. Pushed screens keep it (the iOS default, so don't hide it).

It is covered only by **the camera** (the home, above) and by **modal tasks** over the tabs: New post and "Report emergency". Those are tasks with a clear end (Done / Post / Cancel). Showing tabs there would invite leaving halfway and losing the photo or draft. This is how Camera, Mail compose and Instagram's composer behave. A scan on the home ends on the camera, fresh for the next cat; the camera's Close is there only with photos taken or a case begun.

Minimized = one circle with the current tab (native). Identifiers: `tab.feed`, `tab.scan`, `tab.social`.

## 4. Top bars — one pattern everywhere

Top rows are pinned with `.safeAreaInset(edge: .top)` and built only from regular glass: 44 pt circles and 44–52 pt pills. The search placeholder is just "Search".

| Screen | Leading | Middle | Trailing |
|---|---|---|---|
| Feed | circle `square.grid.2x2.fill` → Gallery | search pill | circle `plus` → New post (Help needed: menu "Report emergency" / "Report missing") |
| Gallery (pushed) | circle `chevron.left` | search pill | circle `arrow.up.arrow.down` → sort menu (§6) |
| Social | **member's bar**, the whole row (§10): avatar 44 + "Test Member" + "18 cats met" + chevron → Profile (§16a) | — (no search on Social) | — |
| Pushed detail screens (Profile, a person's page, Emergency case) | circle `chevron.left` | centered `.headline` title | one optional circle |

On Social, scrolling down folds the member's bar to one line (shorter, never narrower), and scrolling up opens it again, by the same thresholds (the owner, 2026-12-02).

On Feed, the feed tabs sit under the row (§5). On scroll the pill shrinks to a magnifier and merges with the trailing circle (`GlassEffectContainer` + `.glassEffectID` + `.glassEffectUnion`), and the tabs fade up 20 pt. Header background: solid at rest, `.scrollEdgeEffectStyle(.soft, for: .top)` when collapsed.

**Scroll behaviour (Phase 1):**
- Collapse after scrolling down more than 24 pt past the last direction change, once the offset is above 60 pt.
- Expand at offset ≤ 8 pt or on scrolling up more than 24 pt.
- Spring: `.spring(response: 0.42, dampingFraction: 0.86)`.

**Phase 2 (optional, §17 task 10):** the calm expand (expand only on tap, at the top, or after a fast flick up) needs a custom tab bar behind a debug toggle.

## 5. Feed — `50:293`, `50:301`, `50:310`

- Feed tabs, Reddit "For You · Following" style:
  - **Feed** · **Help needed**, `.headline`, leading-aligned;
  - selected = primary text with a 3 pt underline exactly as wide as the word;
  - unselected = secondary text;
  - red dot after "Help needed" while cases are open;
  - the underline slides with `matchedGeometryEffect`.
- **Feed** = encounters + polls. **Help needed** = emergency + missing, open first.
- **Encounter** (`26:248`):
  - header: avatar, "**First Tester** met **Professor Pumpkin**" (cat name orange → profile), time only ("2 hr ago"), `ellipsis`;
  - photo 4:5, radius 28, glass chip with the cat name;
  - `heart`;
  - caption.
- **Emergency card** (`26:274`), **no photo**:
  - tag + "12 min · 180 m";
  - title ("Injured cat");
  - "Possibly Bamba ›" row;
  - body;
  - green "2 on the way";
  - actions: "I can help" (red, prominent glass), share, map.
  - Tap the card → Emergency case.
- **Missing card** (`26:327`):
  - tag + age;
  - name;
  - "Last seen Mon 18:30" (no place);
  - photo;
  - one-line description;
  - "I saw her" → Scan with the case attached.

## 6. Cats gallery — `50:318`

- Pushed from Feed. Top bar per §4. Tab bar visible.
- **Cat of the day** at the top, above the masonry, while nothing is searched: its photo and name, which open its profile; no place (§1). Back by the owner's word, 2026-12-02.
- Two-column masonry (custom `Layout`, shortest column first). Tiles: photo, radius 20, **name only**.
- Also used as a picker (New post "Cat" row).
- **Sort** (`57:1230`): a small native menu, nothing custom. On iOS 26 `Menu` is glass.
  - `Menu { Picker("Sort by", selection: $sort) { … }.pickerStyle(.inline) } label: { Image(systemName: "arrow.up.arrow.down") }`.
  - Options: **Most met** (default), **Recently seen**, **Highest GPA**, **Name**. A checkmark marks the current one.
  - Changing the sort re-flows the masonry with a spring.
- **Collected** (the owner, 2026-12-02: "like Pokémon Go, you collect the cats you met"): a native segmented `Picker` at the top of the gallery, **All cats** · **Collected**.
  - Collected: "N of M cats" and under it a thin orange bar of the same numbers (the owner, 2026-12-08: a little more Pokédex; the system's `ProgressView`, which VoiceOver skips: the words say it), then every cat as a square card (radius 20) in a 3-column grid (2 at the accessibility text sizes), in a fixed order, the order the campus got them, so a slot fills where it stands. The sort menu is hidden there; the search filters by name as in All cats.
  - A cat met: its photo in colour, its name and "met N×"; tap → its profile (§7). VoiceOver: "Hummus, met 3 times".
  - A cat not met yet: its photo greyed and faint, **"?"** in place of the name, never the name. Tap → a small popover, "Meet this cat to collect it.". VoiceOver: "A cat not met yet".
  - Read each time it shows, pulled to refresh, and again a moment after the upload queue goes quiet, so a cat just met fills its slot. Data: `GET /api/v1/me/cats` joined with `GET /cats`.
  - A cat unlocked on this phone (§14) **shines once** the first time its slot is seen filled: a light crosses the photo, an orange ring comes and goes, the card lifts a little. With Reduce Motion, the ring alone. The slot still fills only when the server says the cat was met.

## 7. Cat profile — `50:345`

Pushed; tab bar visible.

- **Hero:**
  - full-bleed photo;
  - glass circles: back, map (→ Map filtered to this cat, §9a);
  - name;
  - two glass pills: "♥ 214" (like, toggles) and "🎓 GPA 3.9" (opens §8).
- **About card:**
  - bio;
  - two stats: **Posts** and **Last seen**.
- **Name poll:**
  - title + "235 votes";
  - 48 pt rows with a trailing percentage;
  - your vote is orange with a check, others gray;
  - before you vote, no percentages;
  - "Suggest a name": large glass button → alert with a text field.
  - Hidden once the cat has a final name.
- **Met by:** avatar, name, time, thumbnail; "See all".

## 8. Grade popover — `54:1063`

- Tapping the GPA pill opens a **popover** anchored to it: `.popover(isPresented:)` + `.presentationCompactAdaptation(.popover)`. On iOS 26 the popover is glass.
- Content: "Your grade" (footnote, secondary) and a **1–4 track**.
  - It's 1–4 so the average *is* the GPA on a 4.0 scale.
  - Track: glass capsule (white at 8 %) with the numbers 1–4.
  - The chosen number sits in an orange droplet that is a bit taller than the track.
- **Tap or slide:**
  - tap a number, or press and drag along the track;
  - the droplet follows the finger and snaps to each number with `.sensoryFeedback(.selection, trigger:)`;
  - release commits.
- After commit: the GPA pill updates with `.contentTransition(.numericText())` and the popover closes after 0.5 s.
- Reopening shows your current grade preselected. You can change it.

## 9. Emergency case — `50:440`

Pushed; tab bar visible.

- Top:
  - back;
  - title "Emergency case";
  - `ellipsis` (Share, Report a problem, Mark resolved for the reporter).
- Content:
  - tag + "Open · 12 min";
  - title;
  - map (non-interactive MapKit, red pin, glass "Open in Maps");
  - "Possibly Bamba ›";
  - body.
- **Photos from helpers:**
  - blurred by default (`.blur(radius: 18)` + `eye.fill`);
  - tap → full-screen viewer;
  - no warning sentence: the blur says it.
- **Updates:** colored dot + "**Second Tester** is on the way" + time.
- Bottom: "I can help" (red, prominent glass, large) + glass `camera.fill`.
  - Pinned with `.safeAreaInset(edge: .bottom)`, so it sits **above the tab bar**.
  - Content scrolls under it with a soft bottom scroll edge.

## 9a. Map — `58:1289`

How the map works:

- **It's Apple's map, ours on top.**
  - Use MapKit `Map` with `.mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))` in dark appearance. Everything in the Figma base layer is a placeholder for that.
  - Hide the default controls with `.mapControls { }`. Keep Apple's attribution and Legal link visible; that's required.
- **No exact spots, no names.** A cat's places are **habitats**: soft orange glows about 30–50 m across, never a pin on a point.
  - The server clusters a cat's sightings and returns only rounded centers plus a radius. Raw coordinates never reach other users.
  - This protects the cats, and it matches the original design's rule: "friends see roughly where — never the exact spot".
  - Draw each habitat as three stacked `MapCircle`s with falling opacity, so the edge looks soft.
- **Markers:** cat photos in circles (`Annotation`).
  - The selected cat: 58 pt with a 3 pt orange ring, and its habitats glow strongly.
  - Other cats: 32–36 pt, white ring, 70 % opacity, faint glows.
  - Cats that overlap stack into a cluster.
  - Your location is the system blue dot.
- **Top row:** back · filter pill "🐱 Simba ✕" (✕ clears the filter → all cats) · locate-me circle (`location.fill`).
- **Bottom:** a glass cat card above the tab bar (photo, name, "Seen 2 hr ago", chevron → profile).
  - Tapping another marker swaps the card with a spring.
  - Tapping the empty map hides the card.
- The tab bar stays (pushed screen).
- The Emergency case map is the one exception: it shows the **exact** red pin, because people need to find the injured cat.

## 10. Social — `53:971`

The owner on TestFlight, 2026-12-02: friends are gone, and Social is the global top of every member; achievements stay as they are; the profile pill was too high, out of proportion and looked past the screen's edges.

- **Member's bar** (the top row, §4; no search, no other control):
  - like the tab bar: the same regular glass capsule (`.glassEffect(.regular.interactive(), in: .capsule)`), a little taller than the tab bar (64 pt);
  - across the whole width less the tab bar's own side margins (20 pt each side), so it sits inside the screen's rounded corners;
  - lower: 12 pt under the status bar and the Dynamic Island, never crammed at the top;
  - avatar 44 + name (`.headline`) + "18 cats met" (`.footnote`, secondary) + chevron at the far end; the whole bar → Profile (§16a);
  - scrolling down folds it to one line (48 pt, avatar 32, "cats met" gone): it shrinks in height, never in width, and the room it takes stays, so nothing under it jumps; scrolling up opens it again (§4's thresholds and spring).
- **Achievements card** (glass, tap → §11):
  - trophy + "1,240 points";
  - "Level 4" + progress bar;
  - row of earned badges.
  - Nothing behind it: the soft orange glow was taken out (the owner, 2026-12-02).
- **Top** (`GET /top`): every member with points, most first, one solid content card (`secondarySystemBackground`, radius 24, hairlines between rows), up to fifty:
  - each row: rank (`.headline`, monospaced; rank 1 orange) · avatar 40 · name (`.body` semibold) · points + small orange `trophy.fill`; nothing else;
  - the same points share a rank (1, 2, 2, 4);
  - **your row** has an orange 12 % tint and your name in orange; VoiceOver says "You";
  - when you are not among them, your row comes under the list after a small gap (`ellipsis`), with your rank ("–" while you have no points);
  - tap a row → that person's page (§16a's layout without settings; Block and Report in its `ellipsis` menu).
  - Nobody a block keeps apart from you, either way, and nobody banned; ranks are counted among the people shown.
- **My posts:** count + 3-column grid.

## 11. Achievements pop-up — `53:1153`

- Overlay over Social:
  - dim at 45 %;
  - clear-glass island `.glassEffect(.clear, in: .rect(cornerRadius: 34))`;
  - morphs out of the achievements card.
- Content:
  - points;
  - level + progress;
  - stats (met / fed / graded);
  - badges 6 of 8 (locked ones show `lock.fill`). Since 2026-12-08 the collection's too, after the others: **Meet-Cute** (the first cat), **High Five** (5), **Purrfect Ten** (10), **Clowder Keeper** (25) and **Every Whisker** (every cat on campus), "Collect … cats." for how.
- **Earn:** a 2×2 grid of small tiles, icon + name + points only: Feed a cat **+20**, Meet a cat **+10**, Post a cat **+15**, Grade a cat **+5**. The values are placeholders; read them from the server.
- Close: tap outside, swipe down, or `xmark`.

## 12. Scan — camera — `50:499`

- The app's home and first screen (§3), full screen; over the tabs only for New post and "Report emergency". Clear-glass controls:
  - on the home, "Feed and more" and "Collection" (§3); close only with photos taken or a case begun (over the tabs, always);
  - "Auto" (automatic photos, §12a) and flash;
  - library thumbnail (PhotosPicker; a picked photo goes through the same recognition);
  - shutter (white disc, orange paw);
  - flip.
- **No hint text.** Corner brackets do the talking.
  - Run Vision `VNRecognizeAnimalsRequest` on the preview, on device. It returns cat bounding boxes.
  - When a cat is found, the brackets spring to its box and turn **orange**. When there's no cat, they're white and centered. Green: see §12a.
  - Shutter is always enabled.
- From a Missing case: a small glass capsule with the missing cat's name under the top row.

## 12a. Scan — live recognition and automatic photos (the owner, 2026-12-02, 2026-12-03 and 2026-12-08; no frame in the design)

- While a cat is in the brackets, a clear-glass card sits just above the cat's box and moves with it. The accent is the photo, not the name.
  - **Guess:** the guessed cat's cover, a rounded square of 96 pt. Under it, small, **"Simba?"**, always with the question mark; smaller, "met 3×".
  - **Unsure:** the same card, same size, with a cat's outline where the photo will be and **"?"** under it: fewer than three looks, a top guess still changing, no model, or no labeled cats. A guess arrives with a cross-fade.
  - **No number on the card for anyone.** Admins see the similarity in §13, as before.
  - The card stays above the box, inside the safe area, clear of the top controls and of the shutter row and photo strip. The whole card is the tap target.
  - VoiceOver: "Maybe Simba, met 3 times" or "A cat, not known yet". The caption follows Dynamic Type.
- **Bracket colours** replace the number:
  - white: looking, no cat;
  - orange: a cat in view, guess not settled;
  - green (system green): the top guess has held for three updates.
  - The stroke grows slightly with the share of recent looks that agree. Green means the looks agree, not that the guess is right. No confidence threshold.
  - Case mode stays red; new-post mode stays white and orange. Colour changes fade.
- **Automatic photos.** The camera takes a photo by itself when a frame is worth keeping: the cat large and whole in the frame, sharp, and a new view (the phone turned around the cat, or the model sees a different view). The best frame of about a second; at most six per encounter.
  - Feedback: a soft haptic, the thumbnail in the strip, a brief flash of the brackets. No sound.
  - **Auto** switch in the top row beside the flash. On by default, remembered.
  - Not while the shutter is held, not in case mode, not in new-post mode.
  - Once per encounter, when two photos come from nearly the same place: "Walk around the cat" above the shutter, for a few seconds.
  - The shutter is unchanged: tap for a photo, hold to record.
- Tap the card: the sheet of §13 on the live guess.
  - With photos in the strip (automatic or by hand): they are the encounter's photos, as after "Ready". "Retake" goes back to the camera.
  - With none: "Not sure" takes the place of "Retake" and goes back to the camera; the answer keeps about four frames of the live view as the encounter's photos.
- Pointing sends nothing. Automatic photos stay on the phone like any others until the member says which cat, then §14.
- No card in case mode (red), in new-post mode, or while a hold records.
- **In AR** (the owner, 2026-12-08: "like Pokémon Go: AR, real 3D"). The plain scan's back camera is ARKit world tracking, drawn by RealityKit, on phones that have it.
  - **The card is in the room.** When the cat has a place there, the card floats over the cat in 3D: the cover on a rounded plane, **"Simba?"** and "met 3×" under it, light and readable in daylight. It always faces the camera, follows the cat smoothly, floats gently, scales in when it appears, and has a soft shadow on the ground.
  - Same rules as the 2D card: always the question mark, no number for anyone, the same "unsure" card, the same tap, the same VoiceOver words.
  - **Fallback:** with no place for the cat (tracking limited, no surface, the first second) the 2D card above the box, as before. The brackets stay 2D in both, with their colours.
  - **Not AR:** the front camera, case mode, new-post mode, and phones without world tracking keep the plain camera. Flipping to the front camera leaves AR; flipping back returns to it.
  - **No depth sensor.** Plain world tracking only; the place is for drawing and for the photo's angle, never for recognition.
  - **Every photo keeps its angle around the cat:** azimuth from the encounter's first photo, elevation, distance. Automatic photos take "a new angle" as 25° of azimuth from every kept photo. Kept on the phone; not sent yet.
  - **Caught.** On "Meet", where AR is still up behind the sheet, the camera returns for about a second: the card, with the chosen cat's name and no question mark, spins with a burst of sparks where the cat was; then §14. Reduce Motion: no spin, no sparks.
  - Shutter: a full-resolution still; hold to record as before; the flash is the torch.
  - The session pauses when Scan closes or the app leaves the screen.

## 13. Scan — which cat? — `50:523`

- Photo frozen behind. Native sheet `.presentationDetents([.medium, .large])` (glass on iOS 26). "Retake" pill top-trailing.
- Title "Which cat is it?". Three candidates, **names only**. The best match is preselected (orange ring, check, "Best match"). If nothing passes the threshold, nothing is preselected.
- "New cat" (`plus`) and "Browse all" (`square.grid.2x2.fill`): large glass, equal width.
- Primary: **"Meet Simba"** (orange, prominent glass). The name follows the selection.

## 14. Scan — you met Simba — `54:1185`

This is the heart of the app: **photo → see the cat → (maybe) post**.

- After "Meet", the sheet expands into the cat's profile. The candidate photo grows into the hero with `matchedGeometryEffect` / zoom transition, so it feels like one continuous move.
- The **hero is the photo you just took.**
- The **encounter is recorded right away** (meeting counts without posting). A glass toast "🐾 Met +10" drops in at the top and fades after 2 s.
- Same profile content as §7 (pills, About, poll if open, Met by with **You · Just now** first). The tab bar is **not** shown (modal flow).
- Glass back circle top-leading → back to the candidates ("not this cat"). Map circle top-trailing.
- **The unlock** (the owner, 2026-12-08: "like Pokémon Go, but for cats"; no frame in the design). When the cat said is not in the member's collection, the cat met opens with a full-screen moment over it, until a tap or a swipe:
  - the screen dimmed to black, an orange glow behind;
  - the cat's card (cover, radius 20, its name; solid, with an orange edge) spins in on a spring, a turn and a half about its upright axis in perspective (`rotation3DEffect`), its back the collection's "?" until it lands face up;
  - as it lands, a burst of small stars and dots (`TimelineView` + `Canvas`) and the success haptic;
  - **"New cat!"**, the name, **"8 of 24 collected"** with a bar, then each badge this meeting earns, "Achievement: High Five" (regular glass capsules), then "Tap to continue";
  - Reduce Motion: no turn, no stars, no spring: the same words fade in (0.2 s).
  - The phone decides, at "Meet": a cat neither in the collection it last read (`GET /me/cats`, read when Scan opens, on the home's camera once someone is signed in, and whenever the collection shows) nor said on this phone since is new. It never waits for the server. Offline since Scan opened, it cannot tell, and the cat met is as before.
  - Display only: Meet and Done send what they sent. Reusable (`UnlockView`: the cat, its cover and the counts in), for any camera's own moment.
- **A cat met again** gets a smaller touch instead: the toast says **"Met again · 3×"** (the count with this meeting), its paw bounces once with a light haptic. A badge it earns (Cat Whisperer, the tenth different day with one cat) comes as a second toast, "Achievement: Cat Whisperer".
- Bottom bar, pinned: **Done** (large glass, 120 pt) + **Post** (large prominent orange, fills the rest, `plus`).
  - Done closes the flow.
  - Post → New post with the photo and the cat filled in.

## 15. Browse all — `55:1161` · New cat — `55:1221`

**Browse all:**
- Large sheet over the frozen photo.
- Glass close circle + glass search pill.
- 3-column grid of square photos (radius 22) with the **name only** (one line, truncated).
- Tap a cat → §14 for that cat.

**New cat:**
- Small sheet sized to its content (custom detent).
- Close circle, title "New cat".
- One field "Suggest a name" (optional; it becomes the first option of the cat's name poll).
- **Add cat** (orange, prominent).
- Add → §14 for the new cat.

## 16. New post — `50:558`

- Full-screen modal, no tab bar. Toolbar: `xmark` (cancel) and **Post** (prominent, orange). Post is enabled once there's a photo and a cat.
- Photos row:
  - 4:5 photos with a remove button;
  - an "Add photos" tile → PhotosPicker, up to 5.
- Description: multi-line text field. No visible counter; hard limit 300.
- One grouped list:
  - **Cat** (avatar + name ›, opens the gallery picker);
  - **Location** toggle (attaches coordinates, shown only on a map).

## 16a. Profile — `59:1338`

Pushed from the Social profile pill; tab bar visible (Social).

- Avatar 104 pt with a glass pencil badge → change photo.
- Name (large title) — tap to edit. "@test.member".
- Stats card, two equal columns: **Cats** 18 · **Posts** 18 (Friends went on 2026-12-02).
- **Cats met ›**: a row of round cat photos with names, the last one is "+14" → the full list.
- Settings as an inset-grouped list, iOS-style colored icon tiles:
  - Language "English";
  - Appearance "Dark".
  - Then Privacy, then **Sign out** and **Delete account** in red (delete asks for confirmation).
- A person's page (from a row of Social's top or a post's author) uses the same layout without settings: Cats only, and **Block** and **Report** in the `ellipsis` menu.

## 16b. Friends — `60:1380` (removed)

**Removed on 2026-12-02** with every other part of friends (§1, §10): taken out of the app. What follows is kept for the record only.

Pushed from Social (Friends card) or Profile (Friends stat).

- Top: back · "Friends" · add-friend circle → §16c.
- Native segmented `Picker`: **This month · All time**.
- One ranked list:
  - rank;
  - avatar 40;
  - name + @username;
  - trailing count + small orange `pawprint.fill` (cats met). No other text.
  - **Your row** has an orange 12 % tint and your name in orange. Rank 1 number is orange.
- Search: `.searchable` hidden until you pull down.
- Long-press (context menu): Remove from friends, Block, Report.

## 16c. Add friends — `60:1575` (removed)

**Removed on 2026-12-02** with friends (§1, §10): no invite, no search by username, no contacts. Kept for the record only.

- Top: back · "Add friends".
- Glass search pill "Username" → results inline, each with **Add**.
- **Invite card:** link icon, "Invite with a link", "They join as your friend", **Share** (prominent orange) → share sheet with `bgucats.app/i/<code>`.
- **From contacts · 3:** people from your contacts already on BGU Cats, each with **Add** (small prominent orange) or **✓ Added** (small glass).
  - Before access is granted, this section is one row "Find friends from contacts ›" → system permission.
  - Numbers are only matched, never stored.

## 17. Tasks (in order; up to three to a pull request, CLAUDE.md)

1. **Shell + native tab bar**, Scan as action (§3). Evidence: tab bar on Feed, Gallery and Cat profile; minimized circle; Scan cover with the tab unchanged.
2. **Top bars + feed tabs + scroll collapse** (§4, §5 tabs).
3. **Feed cards** (§5). Next to `50:293`, `50:310`.
4. **Gallery + Cat profile** (§6, §7). Next to `50:318`, `50:345`.
5. **Grade popover** (§8). Recording: tap, slide, commit, reopen.
6. **Social + Achievements** (§10, §11). Next to `53:971`, `53:1153`; recording of the morph.
7. **Camera with live cat brackets** (§12). Recording with a test video of a cat.
8. **Which cat → You met → Post** (§13, §14, §16). Recording of the whole chain, with nothing cut.
9. **Browse all + New cat + Emergency case** (§15, §9).
10. **Map** (§9a). Evidence: screenshot next to `58:1289` + recording of filter clear, marker tap and locate-me. Test that no API response contains raw sighting coordinates.
11. **Profile + gallery sort menu** (§16a, §6). Next to `59:1338`, `57:1230`. (Friends and Add friends, §16b–c, were removed on 2026-12-02.)
12. **(Optional) Calm expand** (§4 Phase 2), behind a debug toggle.

Not designed yet — build plain placeholders titled with the screen name: report emergency, report missing, the three settings detail screens, full "Cats met" list.

## 18. Acceptance checks (every PR)

- `xcodebuild test` is green. UI tests use these identifiers:
  - `tab.*`, `chrome.top`, `feed.switch`, `post.<id>`, `case.<id>`;
  - `home.tabs`, `home.collection`, `home.camera` (§3);
  - `scan.candidate.<n>`, `scan.meet`, `met.post`, `met.done`;
  - `grade.track`, `newpost.post`.
- Evidence comes from the iPhone 17 Pro simulator in Dark mode: `xcrun simctl io booted screenshot` / `recordVideo`.
- Put each screenshot next to its Figma frame. Layout, spacing, type and colors must match. Glass will look different, and that's expected.
- Re-run with Reduce Transparency ON and Dynamic Type `accessibilityExtraLarge`. Attach both.
- **Text audit:** list every visible string on the screen in the PR. Anything not in Figma needs a reason.
- Not allowed:
  - hand-made blur or materials in place of glass;
  - fixed font sizes;
  - hex colors except the tag tints;
  - place names;
  - a 4th tab;
  - hiding the tab bar on pushed screens.
