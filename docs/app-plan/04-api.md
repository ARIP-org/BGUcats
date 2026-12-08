# The API

Three groups of routes: the new member API (`/api/v1/…`, the
`bgucats-app` Lambda), the capture routes that exist and change a little,
and new desk routes for admins (both in the existing `bgucats-admin`
Lambda). Shapes are sketches; the session that builds a route settles its
fields and records them here.

## Conventions

- **Who:** every route needs the Cognito token, as today. "Member" below
  means an active user: not banned, not being deleted, terms accepted.
  With the `social` flag off, every `/api/v1/` route answers 404.
- **Ids from the phone.** Posts, proposals and reports carry a ULID the
  phone made. Sending the same one twice is the same request, answered
  the same way. Likes, votes, blocks and devices are `PUT` and `DELETE`
  on a key, so they repeat safely by construction.
- **A status code is a contract with the outbox**
  (`docs/notes.md`). `web/outbox.js` drops a request on a permanent
  error. So: 400 and 403 mean "never"; 404 means "never" and is used
  only when retrying cannot help; **425 Too Early** means "not yet" (since
  B3a: a post whose photos are still uploading, code `not_ready`); 429
  means "later" and carries `retryAfter` in seconds. The outbox already
  retries both: `isPermanent` in `web/outbox.js` lists 400, 403, 404 and
  409 only. (The plan first said "409 with retry"; 409 is in that list, so
  it would have been dropped.)
- **Errors:** `{"error": "words for a person", "code": "machine_word"}`.
  Codes used below: `not_admitted`, `terms_required`, `banned`,
  `rate_limited`, `not_ready`, `not_yours`, `gone`, `name_taken`,
  `not_accepted`, `already_posted` (409, since B3b), and `try_again`
  (503: a race that a retry resolves; the outbox retries a 5xx).
- **Lists:** `?cursor=` in, `"cursor"` out, absent on the last page.
  Opaque.
- **Photos:** every photo in a response is
  `{"thumb": url, "medium": url}`, signed, with the long cache header the
  app already relies on (`stablePhotoUrl` in `web/app.js`). A photo of
  a post (the feed, a post, a cat's posts) and of a cat's page also
  carries `origin` (since #108): `"gallery"` for one picked from the
  phone's gallery, which was not made on the spot, and `"camera"` for
  every other, the bots' included.
- **Never sent to a member:** anyone else's email or phone; a cat's
  `adminNotes`; another person's pending items; moderation scores.
- **Reads that decide "exists or not" are strongly consistent,** as
  `_item` in the existing handler is.

A person, as others see them:
`{userId, username, displayName, avatar, found, since}`, plus
`friend` (`yes` / `requested` / `incoming` / `no`) relative to the caller,
`friendSince` and `me` (since B5a; only `yes` and `no` until there are
requests). Only what is published: a name or photo still being checked is
its owner's alone.

## The member API: `/api/v1`

### Me

| Route | Does |
|---|---|
| `GET /me` | The caller's profile, role, counters, and the **flags**. Creates the user on the first call (D1's rule applies: `not_admitted` if the address is not let in). The client calls this first, always. Since B3b `counters` is `{all, month}`, each `{catsMet, encounters}`, a second or two behind a pick or a label. Since H1 (`09-cases.md`) `cases` is `{member, responder, open}`. Since H6 (no marks): `open`, the account has cases for every member (its `cases` flag); `member`, the caller may open one (the flag on, and their cases not stopped); `responder`, the caller is an admin, who also closes one alone. Since H6, 2 (CA13) also `alerts`: the caller turned on "Tell me about cats that need help" (a volunteer). All false while the flag is off. `member` and `responder` are kept for the iPhone app on `main` until H7 reads `open`. Never part of any other person's answer |
| `POST /me/terms` | Records acceptance of the terms' current version. Until then every write answers `terms_required` |
| `PATCH /me` | `displayName`, `language`, `theme`, `notifications`: only the fields sent change, and the answer is `GET /me`'s. A new display name is shown to its owner at once (`namePending: true`) and to others after moderation. The name needs the terms and counts against 10 changes a day; the settings need neither. Since B1a. **Since H6, 2** (CA13), `caseAlerts` (true or false, else 400): the volunteers' switch, "Tell me about cats that need help", off until the person turns it on and theirs to turn off at any time; read back as `cases.alerts`. On, the profile also goes on `GSI1` as `CASEALERTS`; off, it leaves it, in the same write, conditional on the profile being active. With the `cases` flag off the key is ignored like any unknown one (alone, it is 400 "nothing to change"). A stopped person may turn it on. `DELETE /me` and a ban turn it off |
| `PUT /me/username` | Chooses the username: 3–20 of `a-z 0-9 . _`, a letter or digit at each end, no two separators in a row, stored in lower case; `bad_username` otherwise. `name_taken` if in use or on the reserved list. One transaction, so the old name is free as the new one is held. Needs the terms; 10 tries a day, a refused one included. Published at once until C1 checks it. Since B1c |
| `POST /me/avatar` | Returns an avatar id and a presigned upload that pins key, type and size (JPEG, 200 KB). Needs the terms; 5 a day. Since B1b |
| `POST /me/avatar/{avatarId}/complete` | Confirms the object, checks its first bytes, refuses one that is not a JPEG or still carries EXIF, XMP or IPTC (`bad_photo`, and the object is deleted); the avatar goes to moderation, its owner's meanwhile (`avatarPending`). Answers like `GET /me`. Removes the photo it replaces and any upload never confirmed |
| `DELETE /me/avatar` | Removes it, published or waiting: every version of every object under the person's `avatars/` prefix |
| `PUT /me/devices/{deviceId}` | Registers this phone's push token and Apple environment |
| `DELETE /me/devices/{deviceId}` | On sign-out, and when the switch is turned off |
| `GET /me/posts` | The caller's posts, pending and hidden ones included, each with its state |
| `GET /me/cats` | Since 2026-12-02: the app's collection ("like Pokémon Go"). `{cats: [{catId, encounters, days, firstDay, lastDay}]}`, the cat met last first: the caller's `MET#` items (B3b), one Query, with the same numbers as `met` on `GET /cats/{catId}`. They count what the events Lambda counts: the label, else the caller's own pick (or their post's claim when there was no pick), and nothing for a rejected encounter; a second or two behind either. A cat that is gone (deleted, or merged into another) is left out. No names or covers: the app joins with `GET /cats`, which it already holds for the gallery and which is also every slot of the collection, met or not, so nothing here reads a cat's photos or signs one. The caller's own, like every `/me` route |
| `GET /me/invite` | `{code}`. The link is built on the phone, from the address the app was opened at (the custom domain arrives with N4). `GET /me` carries the same code. Since B5a |
| `GET /achievements` | Since B7a. `{points, level: {level, from, next}, counters: {catsMet, encounters, posts}, badges: [{id, earned, at}], rules: [{id, points}]}`. `next` is null at the top level. The badges are every one in `web/achievements.json`, in its order. Names and the rules' text are the app's strings, by id. Since 2026-12-08 the collection's: `meet-cute`, `high-five`, `purrfect-ten` and `clowder-keeper` at 1, 5, 10 and 25 cats met (the events Lambda's, from the same `MET#` items as `GET /me/cats`), and `every-whisker`, every cat `GET /cats` lists met, worked out when asked like `deans-list` (`at` null) |
| `DELETE /me` | Body `{"confirm": "delete"}` (`confirm` otherwise). Marks the account `deleting`, keeps the token's `cognito:username` on it, removes the profile photo's objects, and answers `{"deleting": true}`; the events Lambda signs the person out everywhere, deletes their Cognito user, and then deletes the rest (`03-data-model.md`). From then on every call by the person, a second `DELETE /me` too, is 403 `gone`. Since B10a; the sign-in since B10b |
| `PUT /me/phone`, `DELETE /me/phone` | D5 only |

### People

| Route | Does |
|---|---|
| `GET /friends?period=month\|all` | `{period, people, requests}`. `people`: the caller (`me: true`) and their friends, each a person with `found` for the period and `cats`, the ids of the three cats they met last; most found first, so the podium is the first three. `requests` is 0 until there are requests. Default `month`. Since B5a |
| `GET /top` | The global top (the owner's word of 2026-12-02): `{people, me}`. `people`: the first 50 members by points, most first, each `{userId, username, displayName, avatar, points, rank, me}`; `points` is what encounters and feedings earned, as on `GET /achievements`; `rank` is one more than the people above, so the same points share a place (1, 2, 2, 4). `me`: the caller's own row, with the name and photo they see of themselves, and their rank wherever they are, counted on the whole top when it is not among the 50; `rank` is null while they have no points. Never anyone a block keeps apart from the caller, either way, or an account that is banned or being deleted: left out, and the ranks counted among the people shown. One Query of `GSI2` (`TOP#ALL`, `docs/data-model.md`, "Counters"). Needs no terms |
| `GET /users/{userId}` | `{person}`, with all-time `found`, `cats` and `mutual` (how many friends the caller and they have in common, never who; null for oneself). Their posts are a second call. `gone` for nobody, or an account that is banned or being deleted. Since B5a |
| `GET /users/{userId}/posts` | Their visible posts, newest first, a page of them (D3: the whole campus reads every visible post). Since B5a |
| `DELETE /friends/{userId}` | Removes the friendship, both sides, in one transaction. The same answer if they were not friends. Since B5a |
| `POST /invites/{code}/accept` | Makes the caller and the code's owner friends, in one transaction. `{person}`, the same whether new or already friends; `gone` for an unknown code, an account that is going away, or a block between them; `own_invite` (409) for the caller's own. Needs the terms; 30 a day. Since B5a |
| `POST /friends/requests`, `GET /friends/requests`, `POST /friends/requests/{userId}/accept`, `DELETE /friends/requests/{userId}` | D4, if requests are chosen |
| `PUT /blocks/{userId}`, `DELETE /blocks/{userId}`, `GET /blocks` | Since B8a. Block: the block, its mirror and the end of the friendship, in one transaction; `{userId, blocked}`; twice is once; 50 a day. Unblock: both items; they are not friends again. List: the people the caller blocked, newest first (never who blocked the caller). While a block stands, either way: neither is in the other's feed or a cat's posts, `GET /posts/{id}`, `GET /users/{id}` and its posts answer `gone` exactly as for nobody, and an invite between them does nothing |
| `POST /reports` | Since B8b. `{reportId, targetType, targetId, reason, note?}`. `targetType`: `post`, `user`, `avatar`, `name` (id `{catId}/{nameKey}`), and since H6, 2 `case` (its `caseId`; only while the `cases` flag is on, else 400 like any unknown type). A case that does not exist, that its reporter deleted, or that is the caller's own answers the same and queues nothing. A report never hides or closes a case, however many there are (a post hides at three); it goes to the admins, with a copy of the case for the desk (`case`, `docs/data-model.md`). Reasons are a fixed list (`src/common/reports.py`: spam, offensive, harassment, privacy, not_cat, other). Always answers `{reported: true}`, whether it was the first, a repeat, one's own post or nothing at all, so a reporter learns nothing. 20 a day; does not need the terms |
| `POST /contacts/match` | D5 only. Numbers in, the people among them out; nothing stored |

Search over friends is done on the phone, over the list it already has.

### Cats

| Route | Does |
|---|---|
| `GET /cats` | Every public cat: id, shown name and where it came from (poll, admin, none), cover photo, region, coat, GPA (computed, or null for "—"; absent with the `gpa` flag off), posts, likes, last seen, last fed, first seen. Plus today's cat of the day. Sorted and searched on the phone. A cat that is still a proposal is never in it |
| `GET /cats/{catId}` | The same (`gpa` included, since B7b: one decimal, 4.0 for the most popular cat, null for a cat nobody met in three months or with the `gpa` flag off), plus the description, a few more photos, the poll's summary, and the caller's own vote. Since B3b `met`: `{encounters, days, firstDay, lastDay}` for the caller and this cat, or null |
| `GET /cats/{catId}/names` | Live options with votes, most first, the leader marked, whether the name is locked; the caller's choice; the caller's own pending or refused suggestion with its state; and the cat's `name` and `nameSource` as these options make them (the leader is worked out from the options read, so the page that just voted is never a moment behind). The admins' own name is an option from the start, with no votes. Since B4a |
| `POST /cats/{catId}/names` | `{name}`. Cleans it, refuses blocklisted ones (`not_accepted`; the blocklist arrives with C1), merges with an existing option, records it as pending with the caller's vote. Answers like `GET …/names`. Needs the terms; 10 a day, 3 per cat. Since B4a |
| `PUT /cats/{catId}/vote` | `{nameKey}`. Moves the caller's vote: one transaction, conditional on the vote and on both options being as they were read. Answers like `GET …/names`. Needs the terms; 60 an hour. Since B4a |
| `DELETE /cats/{catId}/vote` | Takes it back. Answers like `GET …/names`. Since B4a |
| `GET /cats/{catId}/posts` | Visible posts of this cat |
| `POST /cats/{catId}/feedings` | `{feedingId, spotId?}`. Logs that the caller fed this cat (D10). Limits: six a day (`rate_limited`); one per cat per person every four hours (`too_soon`, with `retryAfter`). Answers `{lastFedAt, feedingId}`; the same `feedingId` again answers as the first time. 404 with the `feeding` flag off. Since B7c |

There is no route to grade a cat: GPA is computed (D9).

The desk has `GET /api/cats/{catId}/feedings` (the latest twenty, with
who logged each) and `POST /api/cats/{catId}/feedings/{feedingId}/remove`
(admins), for a feeding that was wrong. It only marks the feeding; the
events Lambda puts "last fed" back and takes the points back (since
B7c).

**Cat of the day:** chosen on the server from the Israel date, so
everyone sees the same cat and nothing is stored: among active cats seen
in the last 30 days, the one at `hash(date) mod count`.

**Regions and feeding spots** are a file shipped with the client and
read by the API (`web/regions.json`, O12): for each region an id, names
per language, a centre and radius; for each feeding spot an id, names, a
place and its region. The map is drawn from it; no route.

### The feed and posts

| Route | Does |
|---|---|
| `GET /feed` | A page of cards, newest first: posts, and friends' name votes folded per cat (`03-data-model.md`, "Building a page of the feed"). A vote card (since B5a): `{type: "vote", cardId, createdAt, cat: {catId, name, cover}, name, voters, friendsVoted, poll}`: what the newest of the friends' votes says and which friends say it, and the poll as `GET /cats/{id}/names` answers it, each option with the `friends` who chose it. Built from the poll as it is, so one card holds every friend's vote; the cursor carries the cats already shown, so a cat has one card however many pages its votes span. Each post: author (with `friend` since B5a), cat (or "new", or none), photos, text, `likes`, `liked`, time, and `region` if the caller may see it: the author and, since B5a, the author's friends |
| `POST /posts` | `{postId, sessionId, photoIds, claim, text?, shareRegion}`. `photoIds`: one to 50 different photos (since #105; four before), in the order the post shows them. Fifty is no limit a person meets, every photo of an encounter fits; it only bounds the item and the signed URLs of a card. More is 400. Checks the session is the caller's and every photo is in it and finished uploading (`not_ready` otherwise). Writes the post as pending. `claim` is `{catId}`, `{proposalId}` or null. One post per encounter: another post id for an encounter whose post is not removed is `already_posted` (409). Records the post on the encounter (`ENC.postId`), so the post follows the label |
| `GET /posts/{postId}` | One post. Its author also gets its state, which is how "being checked" is shown and polled |
| `DELETE /posts/{postId}` | The author removes it |
| `PUT /posts/{postId}/like`, `DELETE …/like` | Like, unlike. Answers with the new count |
| `POST /proposals` | `{proposalId, sessionId, nameIdea?, about?, coat?, regionId?, traits?}`. A new-cat proposal for an encounter of the caller's. Coat, region and traits are from fixed lists (`src/common/proposals.py`; region may be `elsewhere`). `about` (since 2026-12-02): what the person says of the cat, up to 280 characters after cleaning like a post's text (line breaks kept), empty is none; answered back on the proposal (`""` when none) and in `GET /me/proposals`. Nothing about it is public until an admin decides; a post that names it is held until then (D7). One per encounter (`already_proposed`, 409) unless the earlier one was rejected; 10 a day. Since B6 |
| `GET /me/proposals` | The caller's proposals, newest first, with their status and, once decided, the cat. Since B6 |

### Cases

A cat that is hurt or sick (`09-cases.md`, H1; since #193, and the
responders' side since #200; **since H6 (#235) open to every member**:
no circle and no responders, the owner's word of 2026-12-01). Every
route here answers 404 `not_found` while the account's `cases` flag is
off, and to a banned person or one being deleted (`cases.may_use` in
`src/common/cases.py`). With it on, every signed-in member opens a case,
reads every one, says "I'm going" and "The cat is OK", and writes on it;
an admin also closes one alone (`cases.may_close`).

| Route | Does |
|---|---|
| `GET /cases/info` | `{ready, stopped, number, label}`: whether a case can be opened now, and the number to call when it is an emergency with who answers it (CA4). `ready` is false, and `number` and `label` null, while no number is set. `stopped` is true, and `ready` false, while two of the caller's cases closed as false reports stop them (CA8); the number is still given |
| `POST /cases` | `{caseId, sessionId, photoIds, kinds, text?, urgency, canStay, catId?}`. `caseId` is a ULID from the phone: the same one again answers the case as the first time (409 if it is someone else's; 404 `gone` once its reporter deleted it). `sessionId` is the caller's own app encounter (404 `gone`, 403 `not_yours`), and `photoIds` one to six different photos of it, in order; a photo whose record is not written yet is 425 `uploading` (the outbox sends again), and a case does not wait for an upload to finish. `kinds`: one or more of `hurt`, `limping`, `eyes`, `thin`, `still`, `kitten`, `other`. `text`: up to 280 characters, cleaned like a post's. `urgency`: `now`, `today` or `wait`. `canStay`: `stay`, `back` or `no`. `catId`: a cat that exists. Needs the terms. 409 `not_ready` while no number is set; 403 `stopped` while the caller is stopped (the same `caseId` again still answers its case); three a day (`rate_limited`, CA8), a deleted case counted. The case starts `sent`, with a history of one entry. The encounter keeps its own rounded place, and nothing is written to the dataset. Moderation never holds it (CA8). Since #208 (CA3), `place?`: `{lat, lon, accuracyM}`, the phone's position at that moment; `lat` −90 to 90, `lon` −180 to 180, `accuracyM` metres, more than 0 and at most 5000; anything else is 400 (the error never repeats it). Stored as sent, not rounded, while the case is open, and rounded to three decimals with `accuracyM` dropped by the write that closes it. Never logged. Answers `{case}` |
| `GET /cases/mine` | The caller's cases, newest first, not the deleted ones: `{cases: [case]}` |
| `GET /cases/{caseId}` | One case, to every member, in their view (below). The first member other than its reporter to read a `sent` case makes it `seen`, in a write conditional on its still being `sent`, with a history entry; the reporter's own reading, and the lists, do not. A case that does not exist, or that its reporter deleted, is 404 `gone` |
| `DELETE /cases/{caseId}` | Since H6. Its reporter only: anyone else, an admin included, is 403 `not_yours` (an admin closes). In one write the case becomes a tombstone (`status` `deleted`, off every list) and its place, who is going and who said it is OK are erased; its messages are deleted after. Every route then answers it 404 `gone`. The same call again answers the same, `{deleted: caseId}`. Its encounter and photos stay. Not a false report; still one of the day's three |
| `GET /cases?state=open\|closed` | Every member (since H6; responders only before). `open` (the default): every case `sent`, `seen` or `going`, `urgency` `now` first, then `today`, then `wait`, the oldest first within each. `closed`: the newest closed first, 20 a page, with `cursor` while there are more (send it back as `?cursor=`; 400 `bad_cursor` for anything else). `{cases: [case], cursor?}`, each in the caller's view |
| `PUT /cases/{caseId}/going`, `DELETE …/going` | Since H6 (CA12). Any member but its reporter says "I'm going", or takes it back (the reporter's is 409 `own_case`: who is going is read by name, and who reported a case is an admin's). The first moves a `sent` or `seen` case to `going`, with a history entry, in the write that adds them; taking it back never moves the status back. The same call twice is once. 409 `closed` with `case` on a closed case. Needs the terms. Answers `{case}` |
| `PUT /cases/{caseId}/ok`, `DELETE …/ok` | Since H6 (CA12). "The cat is OK", one per person, taken back while the case is open. The reporter's is 409 `own_case`. The second different person's closes the case with outcome `ok`, its place rounded as at any close, in the same write, conditional on the status and on how many had said it: two people racing on the second, or an OK against an admin's close, end in one closed case and a 409 `closed` with `case` for the other. The same call twice is once. Needs the terms. Answers `{case}` |
| `PUT /cases/{caseId}/status` | Admins only since H6 (a member is 403 `admins_only`; responders before). `{status: "closed", outcome}`: an admin closes a case alone, with `outcome` one of `ok`, `vet`, `treated`, `not_found`, `cared_for`, `not_needed`, `false_report`. `seen` and `going` are no longer set here (400). The write is conditional on the status read: a close that crosses another is retried on the case as it is, and a closed case closed again another way is 409 `closed`, with `case`. The same close again answers the case and writes nothing. It adds `{status, at, by}` to the history. Needs the terms. Closing as `false_report` counts it on the reporter's profile in the same transaction; the second (and any after) sets `casesStopped`. Answers `{case}` |
| `POST /cases/{caseId}/messages` | Every member who can see the case (since H6; the reporter and responders before; CA5). `{messageId, text}`: `messageId` a ULID from the phone, the same one again answers the first message (409 if it is someone else's); `text` 1–280 characters, cleaned like a post's. Needs the terms. 409 `closed` on a closed case, 404 `gone` on a deleted one; 30 a day per person per case (`rate_limited`). Answers `{message}` |

A case, as every member reads it: `caseId`, `sessionId`, `status`,
`kinds`, `text`, `urgency`, `canStay`, `cat` (`{catId, name, cover}` or
null), `photos` (`[{photoId, thumb, medium, origin}]`, signed like a
post's), `createdAt`, `history` (`[{status, at}]`: never who), `outcome`
(null until it is closed), `waiting`, `call` (`{number, label}`, or null while none
is set), `messages`, and since H6 `going` and `ok` (`[{userId,
displayName}]`: who said "I'm going" and "The cat is OK", by their name
in the app; a deleted account is left out), `goingByMe`, `okByMe`,
`mine` (whether the reader reported it) and `reporter`, null: the app
reads "a member". A message is `{messageId, from, name, text, at,
mine}`: `from` is `reporter` or `member` (`responder` on one written
before H6); the reporter's carry no `name`, anyone else's carry their
name in the app. `waiting` (since #214, H4): for a case still
`sent`, `{since, overdue}`: `since` its `createdAt`, and `overdue` true
once two hours (`WAIT_FOR_A_PERSON` in `src/common/cases.py`) have passed
with nobody else reading it, when the app says plainly that nobody has
looked yet and gives the number to call (CA4); null for any other
status. It is worked out from the clock when the case is read: nothing
runs on a schedule and nothing is written. Every view has it, and it
does not change the lists' order. As an admin sees it, all of that and
`reporter` (`{userId, displayName, avatar}`, null once the reporter's
account is deleted), `history` as `[{status, at, by: {userId,
displayName}}]` (`by` null for a deleted person), the reporter's name on
their messages, `falseReports`: how many of the reporter's other cases
were closed as false reports, and `place` (since #208, CA3): `{lat, lon,
accuracyM}` exactly as the phone sent it while the case is open, `{lat,
lon}` rounded to three decimals once it is closed (or once the reporter's
account is deleted), null when none was sent. No other view has `place`
in H6: showing it to every member edits a rule of `CLAUDE.md`, and is the
next issue, in the owner's lane.

Messages come oldest first. `name` is null once the writer's account is
deleted, and on the reporter's own messages to everyone but an admin;
`mine` is whether the reader wrote it. Nobody's address or phone number
is ever in it.

**The area on a post** is never taken from the phone's word. When
`shareRegion` is true the server takes the session's stored location
(already rounded to about 100 m), finds its region in the regions file,
and stores only the region id on the post. No location on the session →
no area.

## The capture flow, end to end

What the phone sends, in order, for "scan, choose Simba, write two lines,
post". Steps 1–4 exist today and keep their write order.

| # | Request | Lambda | Notes |
|---|---|---|---|
| 1 | `POST /api/encounters` | admin | the encounter, with its first photo, as today |
| 2 | `POST /api/encounters/{id}/media` | admin | the photo's record as `pending`; a presigned upload. `origin` (since #108): `"camera"` (the default; null or absent is the same) or `"gallery"` for a photo picked from the phone's gallery; anything else is 400. A gallery photo keeps no place at all: the `lat`/`lon`/`accuracyM` sent with it are ignored, the process Lambda writes none from the file's EXIF (its capture time is kept), and it never places its encounter. Stored on the photo as it is written and never changed: a retry with another `origin` is 409 |
| 3 | upload to S3 | | then the process Lambda, on the S3 event |
| 4 | `POST /api/photos/{id}/complete` | admin | flips to `unlabeled`, conditional on `pending` |
| 5 | `POST /api/encounters/{id}/rerank` | admin | only if `rerank_mode` is not off; the phone never waits on it (`07-rerank.md`) |
| 6 | `POST /api/encounters/{id}/pick` | admin | the answer and the ranking that was shown. `choice` may be `new` (since B6); the route also writes the `ENC` item in the social table (since B3b) |
| 7 | `PUT /api/v1/cats/{catId}/vote` | app | if they voted on the "You met" page |
| 8 | `POST /api/v1/proposals` | app | only for a new cat |
| 9 | `POST /api/v1/posts` | app | only if posting |

All of it rides the outbox. Steps 8 and 9 wait in the queue until every
photo of the encounter has passed step 4, so `not_ready` is rare and
means only "try again shortly".

The embedding, the three candidates and their order are computed on the
phone, as today.

## Existing routes that change

| Route | Change |
|---|---|
| every capture route (`/api/encounters*`, `/api/photos/{id}/complete`, `GET /api/recognition/vectors`) | open to every user, not only to the allowlist. Two access levels, as today: admins, and any user (a collaborator is a user, R1) |
| `POST /api/encounters/{id}/pick` | writes `ENC` (since B3b); accepts `new` (B6) |
| the desk's assign, unassign, merge and reject | for an app encounter, also update `ENC` (`labelCatId`, `rejected`), which is what corrects the person's counters and their post's cat. Since B3b. A merge gives the source the target's cat; labeling a session also updates the encounters merged into it. A rejected encounter's post is removed: its photos are gone |
| `PATCH /api/cats/{id}` | accepts `bio` and `usualRegionId` |
| `GET /api/me` | unchanged for the desk. The member client uses `/api/v1/me` |

The desk's own `GET /api/cats` stays open to every user for now: today's
Capture reads it for "Another cat…". It becomes admins only in the pull
request that moves Capture to `/api/v1/cats` (B2 and E3), not before.

**The desk routes below are the minimum that lets an admin act** on what
users send (R1). They are plain lists with approve and reject in the
desk's current style, until the admin desk is designed.

## New desk routes (admins only)

| Route | Does |
|---|---|
| `GET /api/moderation/queue` | What waits for a person: flagged, errored, or everything while unchecked items are held |
| `POST /api/moderation/{kind}/{id}/resolve` | `{outcome: approve \| reject}`. Applies it, and records whether the admin agreed with the model: the measurement |
| `POST /api/moderation/{kind}/{id}/rerun` | Asks for a fresh run of a stuck item |
| `GET /api/moderation/stats` | Per question: how often the model and the admin agreed at the current thresholds, and what other thresholds would have done |
| `GET /api/reports`, `POST /api/reports/{id}/resolve` | Since B8b. The queue (`?status=`, default `open`): one entry per thing reported, oldest first, with the thing as an admin needs to see it, how many people reported it, and each report's reason, note and reporter's username. Resolve `{action: dismiss \| hide \| remove}` answers every open report about that thing: `dismiss` closes them and puts back a post the reports themselves had hidden; `hide` and `remove` act on a post; `remove` on a name takes it out of its poll. `ban` (since B8c) bans a reported person. **A case (since H6, 2, CA8):** the entry's `target` is `{type: "case", caseId, status, outcome, kinds, text, urgency, createdAt, photos, reporter, falseReports, stopped, gone}`: what the reports carry of the case (the desk's role does not reach `CASE#`; the events Lambda keeps `status` and `outcome` current on them), the username of who opened the case and how many of their cases were closed as false reports in all, from their profile; never the place. `dismiss` closes the reports and leaves the case; `remove` marks them, and the events Lambda closes the case as `false_report` exactly as an admin's close in the app does (history, place rounded, the reporter's count, their stop at the second, the reporter told it closed), once however many reports carry the decision, and not at all if the case is already closed or deleted; `hide` and `ban` are 400 |
| `GET /api/proposals`, `POST /api/proposals/{id}/approve`, `…/merge`, `…/reject` | Since B6. `GET ?status=` (default `open`), oldest first, with the session's photos and the proposer's username. Approve `{name?}` (default the name idea) creates the cat with the proposal's id, sets its coat, usual place and (since 2026-12-02) description (`bio`, from the proposal's `about`, which the queue shows) from the proposal, and labels the session with the queue's assign; merge `{catId}` labels it as that cat; reject closes only the proposal (the session stays in the queue). Labeling updates `ENC` as any label does; the events Lambda then publishes the waiting post under the cat, or hides it on reject. A second, different decision is 409. Shown at the top of the desk's Queue |
| `GET /api/people`, `POST /api/people/{userId}/ban`, `…/unban` | Since B8c. The list: everyone who has opened the app, newest first, with their email, status and who banned them. A ban is a mark on the person (`status = banned`): the member API then answers them `banned` (403) on every call, the desk's API refuses their writes, and the events Lambda hides their posts; `unban` puts back the posts the ban hid. An admin is not banned (409), nor oneself (400) |
| `PUT /api/people/{userId}/cases` | Since H1 (`09-cases.md`). `{stopped: false}` (since #200, CA8) lifts the stop two false reports put on the person's cases and answers `{userId, casesStopped}`; `true` is 400, since only an admin's close sets it, and lifting keeps the count, so the next false report stops them again. 404 for nobody and with the app off. **Since H6** the two marks it set (`member`, `responder`: `casesMember`, `casesResponder`) are retired: those keys are ignored, not an error, and nothing is written for them. `GET /api/people` carries `casesStopped` for each person, and `casesOn`, the account's `cases` flag, which decides whether the desk shows the number to call and "Lift" |
| `GET /api/cases/settings`, `PUT /api/cases/settings` | Since H1 (`09-cases.md`, CA4). The number to call when it is an emergency: `{number, label, setBy, setAt}`. `PUT {number, label}`: `number` up to 40 characters of digits, spaces, `+`, `-`, `(`, `)` with at least one digit; `label`, who answers, up to 60, cleaned like any text. An empty `number` clears both, and then no case can be opened. Settable with the `cases` flag off (the number comes before the flag); 404 with the app off. The log says that it was set and by whom, never the number. Shown on the desk's People screen while `casesOn` |
| `POST /api/posts/{postId}/hide`, `…/restore`, `…/remove` | Since B8b. Marks the post (`modAction`); the events Lambda carries it out with the cat's counters. A removed post is not put back |
| `GET /api/cats/{catId}/names` | Since B4b. Every option whatever its status, most votes first, each with its votes, whether it leads and its author's username; the name the app shows now and why (`source`: `locked`, `poll`, `admin`, `none`); the lock and who set it |
| `POST /api/cats/{catId}/names/remove` | Since B4b. `{nameKey}` removes an option; its votes go with it, and the name cannot be suggested for this cat again. The key is in the body, not the path as first planned: a name may hold a slash. Only marks the option; the events Lambda takes the votes away. Removing twice is removing once. Answers like the `GET` |
| `POST /api/cats/{catId}/name-lock` | Since B4b. `{name}` locks the shown name (any name, up to 80 characters); null unlocks. The poll goes on underneath. Answers like the `GET` |
| `POST /api/encounters/{id}/rerank` | Listed above; any member, own encounter |

## Push

Sent by the events Lambda, never by a request. Payloads carry no text a
person wrote: "Maya posted a cat", not the description, so an unchecked
or later-removed text never sits on a lock screen. Tapping one opens the
post or the friends screen by id.

**Built in B9** (`notify` in `src/events/handler.py`, the sending in
`src/events/push.py`). Four things are told (D18):

| What happened | Who is told | It says | `opens` |
|---|---|---|---|
| A post became visible | The author's friends (at most 200) | "{name} posted a cat" | `post`, its id |
| Someone accepted an invite link | Whose link it was | "{name} joined with your invite" | `person`, their id |
| A name took the poll's lead with at least two votes | Who suggested it | "A name you suggested is in the lead" | `cat`, its id |
| An admin approved a new cat | Who proposed it | "The new cat you added was approved" | `cat`, its id |

**A case's, since #214** (H4 of `09-cases.md`, the part with no clock;
`tell_case` and `tell_case_message`), with the account's `cases` flag
and `push` both on. Fixed words, and the case's id: never the note, a
message, a name, a kind of injury or a place.

| What happened | Who is told | It says | `opens` |
|---|---|---|---|
| A case was opened | Every volunteer (`caseAlerts`, since H6, 2) and every admin, never the reporter (every responder too before H6) | "A cat needs help: a new case" | `case`, its id |
| It moved to `going` (the first "I'm going") or `closed` (two "OK"s, an admin, or an admin's `remove` on a report about it) | Its reporter (not when the reporter moved it) | "Someone is going to the cat", "Your case was closed" | `case`, its id |
| Anyone but the reporter wrote on it | Its reporter | "A new message on a case" | `case`, its id |
| The reporter wrote on it | Everyone who has acted on it (moved it, said "I'm going" or "The cat is OK", or written on it); every admin while nobody has | "A new message on a case" | `case`, its id |

A case its reporter deleted tells nobody, and a message on it neither.
`seen` tells nobody (since H6, 2: `09-cases.md`, "Telling the
volunteers", tells the reporter of "I'm going" and the close only; it
was "Your case was seen" from #214). One push per new case and never a
second, nothing on a clock (#215). The volunteers are read from `GSI1`
`CASEALERTS` (the profiles whose switch is on) and each profile is read
again before sending; the admins from the allowlist's index in the
dataset (`GSI2` `ENTITY#ADMIN`) and their sign-in (`IDENTITY#{email}`):
nothing is scanned. The old pointer (`GSI1` `CASESRESPONDERS`) is no
longer read or written. A case's notifications are not counted in the
day's five and not stopped by it; told once each, as the others are.
**Whose switch decides:** a volunteer's new-case push follows
`caseAlerts` alone, whatever `notifications` says; an admin who is no
volunteer is told of a new case only with `notifications` on, as
before; every other case notification ("I'm going", the close, a
message) follows `notifications`. The events Lambda reads the `cases`
flag from a `FLAGS` variable, as the two APIs do.

`{name}` is the shown name (the published display name, or the username),
the one thing in a payload a person chose. The words are the reader's
language's (`push.*` in `web/i18n/`). The payload: `aps.alert` (title "BGU
Cats", the body), `aps.sound`, `aps.thread-id` and `what` (the kind), and
`opens` (`{kind, id}`) for the phone to act on (N2).

Not told: with the `push` flag off; to someone whose `notifications` is
off (a volunteer's new case aside, above), who is not active or who has no device; the same thing twice; and
past five in a UTC day (`USER#{id}` / `PUSHED#{day}`: one conditional
write takes a place and refuses a repeat). A device Apple calls gone is
deleted. A failure to tell never fails the change that caused it.

`PUT /me/devices/{deviceId}` takes `{apnsToken, environment}`: lowercase
hex, and `production` (TestFlight, the App Store) or `development` (a
build from Xcode). `deviceId` is an id the app makes once (8 to 64 of
`A-Z a-z 0-9 -`). At most five per person; a sixth removes the one heard
from longest ago. No route returns a token.
