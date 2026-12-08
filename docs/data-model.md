# The data model: every key

One place that lists every item the project stores in DynamoDB, with its
key, its index keys, who writes it, and what it is for. Written
2026-11-12 (milestone F2 of `docs/app-plan/`) from the code itself, not
from memory: `tests/test_data_model_doc.py` fails if `src/` writes a key
prefix this file does not name.

The spec's §6.3 is the origin of the first three entities and stays
authoritative for them. The comment at the top of
`infra/main/dynamodb.tf` explains why the extra shapes exist.

**Keep this file true:** a pull request that adds, removes or changes a
key changes this file in the same pull request.

## The tables

| Table | Holds | Indexes | State |
|---|---|---|---|
| `bgucats-data` | the dataset: cats, sessions, photos, labels, the model's guesses, and the bookkeeping around them | GSI1, GSI2, GSI3 | live since phase 1a |
| `bgucats-social` | everything people do in the app: profiles, posts, polls, blocks, reports, moderation (and friends, from B5a until they were removed on 2026-12-02) | GSI1, GSI2, GSI3 | created by milestone F3 (2026-11-12), with a stream (new and old images) to the events Lambda. Empty until the milestones that write it |

Both: partition key `PK`, sort key `SK`, all strings; on-demand billing;
point-in-time recovery; deletion protection; `expiresAt` is the TTL
attribute (seconds since the epoch). Every index projects every attribute.

## `bgucats-data`

### The indexes

| Index | Partition (`…PK`) | Sort (`…SK`) | Serves |
|---|---|---|---|
| GSI1 | `SESSION#{sessionId}` | the photo's `createdAt` | every photo of a session |
| GSI2 | `STATUS#{status}`, `ENTITY#{kind}`, `VECTOR#{version}` | depends on the item, below | the labeling queue; lists of one kind of item |
| GSI3 | `CAT#{catId}` | the photo's `createdAt` | every photo of a cat, for export and templates |

An index can never be read consistently, and a list read from one may lag
a write by a moment. Nothing is decided on an item's absence from it
(`docs/notes.md`, "DynamoDB").

### The dataset

| Item | PK | SK | GSI keys | Written by | Notes |
|---|---|---|---|---|---|
| Cat | `CAT#{catId}` | `META` | GSI2 `ENTITY#CAT` / `createdAt` | admin API | `name`, `notes` (the admins' own, never sent to a user), `photoCount`; since B2 the public `bio` (≤ 280; since 2026-12-02 a cat made by approving a proposal starts with the proposal's `about`, if it had one) and `usualRegionId` (an id from `web/regions.json`) |
| Session | `SESSION#{sessionId}` | `META` | app encounters: GSI2 `ENTITY#ENCOUNTER` / `{email}#{startedAt}`, or `deleted#{startedAt}` once its starter deleted their account (#135), when `startedBy` goes too | ingest; admin API (app encounters) | one encounter with one cat. `catId` is written as `null` and set by a label: a condition on "no label" must accept absent **or** null |
| Photo | `PHOTO#{photoId}` | `META` | GSI1 `SESSION#{sessionId}` / `createdAt`; GSI2 `STATUS#{status}` / `createdAt`; GSI3 `CAT#{catId}` / `createdAt` once labeled | ingest; admin API; process | on GSI2 as `STATUS#pending` from the moment it is written. Statuses: `pending`, `unlabeled`, `labeled`, `rejected`, `duplicate`. `origin = "gallery"` (since #108) on a photo picked from the phone's gallery, written with the record and never changed: it holds no `coarseLat`/`coarseLon`; absent means the camera |
| Byte-identical photo | `SHA#{sha256}` | `META` | | process | `photoId` of the first photo with these bytes. A later one is marked `duplicate` |

S3 keys follow the same IDs (spec §6.2): `raw/{sessionId}/{photoId}.{ext}`,
`derived/{photoId}/thumb-256.webp`, `derived/{photoId}/medium-1024.webp`.

### Recognition (phase 1c)

| Item | PK | SK | GSI keys | Written by | Notes |
|---|---|---|---|---|---|
| The model's guess | `SESSION#{sessionId}` | `PREDICTION#{modelVersion}` | GSI2 `ENTITY#PREDICTION` / `predictedAt` | admin API, from an admin's browser | written only while the session has no label, in one transaction with that check; the first per model version wins |
| A contributor's answer | `SESSION#{sessionId}` | `PICK` | GSI2 `ENTITY#PICK` / `sessionId` | admin API, from the contributor's phone | the latest answer wins; the labeling desk never reads it |
| A photo's vector | `PHOTO#{photoId}` | `VECTOR#{modelVersion}` | GSI2 `VECTOR#{modelVersion}` / `photoId` | admin API, from an admin's browser | ~4 KB of base64. A template only while the photo is labeled; deleted with the photo |

### People and access

| Item | PK | SK | GSI keys | Written by | Notes |
|---|---|---|---|---|---|
| Admin or collaborator | `ADMIN#{email}` | `META` | GSI2 `ENTITY#ADMIN` / `email` | admin API; Terraform (the bootstrap admin) | `role`: `admin` or `collaborator`; no role means admin. Read by the sign-up trigger and on every API call |
| A contributor | `SUBMITTER#{submitterHash}` | `PROFILE` | GSI2 `ENTITY#SUBMITTER` / first seen | ingest; admin API | when someone first showed up, on which channel, from which tracked link. The hash is salted (spec §8.5); for the app it is made from the email |
| A bot user's open session | `SUBMITTER#{submitterHash}` | `ACTIVE_SESSION` | | ingest | the 10-minute window; Done deletes it |
| A bot user's last session | `SUBMITTER#{submitterHash}` | `LAST_SESSION` | | ingest | which session a location sent just after Done belongs to |

### Bookkeeping

| Item | PK | SK | GSI keys | Written by | Notes |
|---|---|---|---|---|---|
| A Telegram message, once | `TGMSG#{chatId}_{messageId}` | `META` | | ingest | the photo this message became, so a redelivered update lands on the same records. Kept when its photo is deleted |
| An album's one reply | `MGREPLY#{mediaGroupId}` | `META` | | ingest | `expiresAt` an hour on: the first photo of an album answers for all of them |
| A bot user's rate | `RATE#{submitterHash}#{minute}` | `META` | | ingest | per-minute counter; `expiresAt` |
| A rate, in `src/common` | `RATE#{key}#{windowStart}` | `META` | | `common.limits` (not called on this table yet) | `key` is `{userId}#{action}`; `expiresAt` a day after the window. The member API will use it on `bgucats-social` |
| A day's landing-page visits | `TRAFFIC#{day}#{referral}` | `META` | GSI2 `ENTITY#TRAFFIC` / day | beacon | counters only, no visitor |
| A tracked link | `LINK#{slug}` | `META` | GSI2 `ENTITY#LINK` / `slug` | admin API | its name and the partner's own numbers |

## `bgucats-social`

**The table exists since milestone F3 (2026-11-12) and is empty:** no
route writes it yet. Each item below arrives with the milestone that
first writes it (`docs/app-plan/08-milestones.md`), and that pull request
corrects its row to what was built. Changes reach the events Lambda
through the stream filter in `src/events/filters.json`, which admits only
the kinds in `src/events/handler.py` (`KINDS`) and never what the Lambda
writes itself (`SELF_WRITTEN`); `tests/events/test_filters.py` holds the
three together.

Why a person's tag is a claim and not a label, the transactions, the
invariants and account deletion: `docs/app-plan/03-data-model.md`.

Same shape as the first table: `PK`, `SK`, three indexes (`GSI1`,
`GSI2`, `GSI3`, each `…PK` / `…SK`), `expiresAt` as the TTL attribute,
on-demand billing, point-in-time recovery, deletion protection,
`prevent_destroy`. A stream with new and old images.

Ids: a user id is a ULID made by the server at first sign-in. Post,
proposal and report ids are ULIDs made on the phone, so the outbox can
retry and land on the same record. Cat, session and photo ids are the
dataset's.

### People

| Item | PK | SK | Holds |
|---|---|---|---|
| User **(written since F4)** | `USER#{userId}` | `PROFILE` | `email` (never sent to others), `username`, `displayName` (the one everyone sees), `pendingName` and `pendingNameAt` (B1a: a changed name, shown to its owner alone until the events Lambda publishes it), `avatarKey` (the published profile photo's object) and `pendingAvatarKey`, `pendingAvatarAt` (B1b: a new photo, its owner's alone until the events Lambda publishes it), `phone` (D5; never sent to others), `language`, `theme`, `notifications`, `inviteCode` (**retired 2026-12-02**, when friends were removed: written on every account made before, by none since, and read by nothing but the deletion of the account, which deletes its `INVITE#` item), `status` (`active` / `banned` / `deleting`; `banned` is written by the desk's API since B8c, with `bannedBy` and `bannedAt`; `deleting` by `DELETE /me` since B10a, with `deletingAt`, `deletingCats` (every cat's id when deletion began, for the job, which cannot read the dataset), `cognitoUser` (since B10b: the sign-in's Cognito username, from the token, for the job's first step) and `deletionStep` (the events Lambda's progress, 0 to 7; the item is deleted at the end)), `termsAcceptedAt`, `createdAt`; `casesMember` and `casesResponder` (**retired by H6**, 2026-12-02: H1's two marks, may open a case and sees and acts on cases; nothing reads them or writes them any more, and a profile marked before keeps them, unread); `casesSetBy` and `casesSetAt` (the admin, by email, who last lifted the stop, and when; before H6 also who set a mark); `casesFalseReports` (since #200: how many of the person's cases an admin closed as `false_report`, counted by the member API in the transaction that closes the case) and `casesStopped` with `casesStoppedAt` (set true in that transaction at the second and any later one, CA8: the person opens no case; set false by the desk's `PUT /api/people/{id}/cases` with `stopped: false`, which keeps the count). None of them is sent to anyone but the desk. On `GSI2` as `ENTITY#USER` / `createdAt`. **Retired by H6:** from H4 (#214) to H6, while `casesResponder` was true, also on `GSI1` as `CASESRESPONDERS` / `{userId}`, for the events Lambda to find the responders; nothing reads it now, and an entry written before stays, unread, until the volunteers' switch below is written or the profile deleted. `caseAlerts` (**since H6, 2**, CA13: the volunteers' switch, "Tell me about cats that need help", set by its owner with `PATCH /me` while the `cases` flag is on; absent or false is off) and, **while it is true, on `GSI1` as `CASEALERTS` / `{userId}`**, written and removed in the same write as the switch, for the events Lambda to find the volunteers without a scan (`_volunteers`). `DELETE /me` and a ban (the desk's `POST /api/people/{id}/ban`) remove `caseAlerts` and the `GSI1` keys in the write that marks the profile; lifting a ban leaves the switch off. Nobody had the switch before the pointer existed, so nobody is missing from it |
| Sign-in lookup **(F4)** | `IDENTITY#{email}` | `META` | `userId` |
| Username lookup **(F4)** | `USERNAME#{username}` | `META` | `userId` |
| Phone lookup (D5) | `PHONE#{hmac}` | `META` | `userId`. The key is an HMAC of the number in international form, keyed with a secret from SSM, so the table holds no list of numbers that can be reversed by trying them all |
| Invite code **(F4; retired 2026-12-02)** | `INVITE#{code}` | `META` | `userId`. The code is random, not derived from the username. Written with every account until friends were removed (2026-12-02), by the owner's decision; no route writes or reads it since. One left from before stays, unread, until its account is deleted, which deletes it |
| Friend **(B5a to 2026-12-02; retired)** | `USER#{a}` | `FRIEND#{b}` | `userId` (a), `friendId` (b), `since`, `via` (`invite`), `by` (since B9: who accepted). Was written and deleted with its mirror (`USER#{b}` / `FRIEND#{a}`), in one transaction, by an invite link accepted, a friend removed, or a block. **Since 2026-12-02 nothing writes or reads one:** friends were removed by the owner's decision. One left from before stays, unread and outside the stream's filter, until either person's account is deleted, which deletes it with its mirror. (A friend request, `FREQ#IN#` / `FREQ#OUT#` for D4, was planned and never written; its key is gone with friends.) |
| Block **(written since B8a)** | `USER#{a}` | `BLOCK#{b}` | `userId` (a), `blockedId` (b), `at`. Mirror: `USER#{b}` / `BLOCKEDBY#{a}` with `userId` (b), `blockerId` (a), `at`; always written and deleted together, in one transaction (which also deleted the two `FRIEND` items until friends were removed, 2026-12-02). One read of a person's `BLOCK…` items is everyone a block keeps them apart from, either way |
| Device **(written since B9)** | `USER#{id}` | `DEVICE#{deviceId}` | `userId`, `deviceId`, `apnsToken`, `environment` (`production` / `development`: which of Apple's two it registered with), `updatedAt`. At most five per person; the events Lambda deletes one Apple says is gone. No route returns a token |
| Counters | `USER#{id}` | `STATS#ALL`, `STATS#{yyyy-mm}` | `catsMet`, `encounters` and `countedAt` **(written since B3b)**; on `ALL` only, **since B7a**: `points` (five for each day a cat was met and posted) and `posts` (encounters that became a post). Planned, not written: `fed`, `namesVoted`, `namesLed` **Since B7c**, on `ALL`: `fedPoints` (ten for each feeding, at most two a day), `catsFed`, `feedings`, `fedCountedAt`, set by `count_feeding` and never by the encounters' recount; the API shows `points + fedPoints`. **Since 2026-12-02**, on `ALL` only: on `GSI2` as `TOP#ALL` / `{points + fedPoints, ten digits}#{userId}` while the person has points and their account is active, so the global top (`GET /top`) is one Query, highest first. Written by the events Lambda after every write of `points` or `fedPoints` and after a ban or its lifting (`place_on_top`, conditional on the points it read), and removed when the points are none or the person is banned; `scripts/place_on_top.py` puts every item where it belongs (staging), and `scripts/recount.py` says where one is not |
| A cat met **(since B3b)** | `USER#{id}` | `MET#{catId}` | `catId`, `firstDay`, `lastDay`, `days` (different days), `encounters`. Deleted when no encounter counts for the cat any more. |
| What a person gives a cat's popularity **(since B7b)** | `USER#{id}` | `METM#{yyyy-mm}#{catId}` | `catId`, `month`, `points`: one for each day they met the cat that month, five more for a day that became a post. The cat's `pop{yyyy-mm}` is the sum of these over everyone, and moves by the difference in one transaction with this item. Deleted at zero |
| Badge **(written since B7a)** | `USER#{id}` | `BADGE#{badgeId}` | `badgeId`, `at` (when it was first earned). The ids are `web/achievements.json`'s. `first-meow`, `night-owl`, `explorer` and `cat-whisperer` follow the person's encounters and are deleted if a label takes the ground from them; **since 2026-12-08** so do the collection's milestones, `meet-cute`, `high-five`, `purrfect-ten` and `clowder-keeper` (1, 5, 10 and 25 cats met: the file's `cats`), counted from the cats the person's `MET#` items are written from, which `GET /me/cats` lists; `name-giver` is kept once earned; `deans-list` and `every-whisker` (every cat `GET /cats` lists, met, by the `MET#` items; since 2026-12-08) are not stored (worked out when asked); `snack-giver` (**since B7c**) is held while the person has a feeding that stands, and deleted when an admin removed their last |
| A person's feeding **(since B7c)** | `USER#{id}` | `FED#{at}#{catId}` | The same fields as the cat's `FED#` item (below): `feedingId`, `catId`, `userId`, `at`, `day` (the Israel date, which the two-a-day rule counts by), `spotId`. Written by the member API in one transaction with the cat's; `removed` is copied here by the events Lambda when an admin removes the cat's. A person's `fedPoints`, `catsFed` and `feedings` on `STATS#ALL` are worked out again from these on every change |
| Last feeding of one cat **(since B7c)** | `USER#{id}` | `FEDCAT#{catId}` | `catId`, `feedingId`, `at`, `atS` (the same moment in seconds). The four-hour rule is this item's write condition (`atS` at least four hours old, or no item), so two phones at once cannot both log; the same `feedingId` again is answered from it. Stays when an admin removes the feeding |
| An encounter, as the app counts it **(since B3b)** | `USER#{id}` | `ENC#{sessionId}` | `userId`, `sessionId`, `proposalId` (B6: the encounter's new-cat proposal), `claimedCatId` (the pick, or the post's claim if there was no pick), `labelCatId` (the session's label, following merges), `rejected`, `day` (the Israel date the encounter began), `hour` (the Israel hour it began, 0 to 23, since B7a, for "Night Owl"; absent on older items), `regionId`, `postId`, `updatedAt` |

`ENC` is the bridge between the tables (`src/common/encounters.py`). The
capture route that records a pick writes it, and so does `POST /posts`;
the desk routes that assign, unassign, merge or reject an app encounter
set `labelCatId` and `rejected` on it from the dataset as it is then. The
events Lambda sees the change, recounts the person's `MET` and `STATS`
from all their `ENC` items, and puts the post on the label's cat. That is
how D8's "taken back if the label disagrees" happens without a stream on
the dataset table. Only for someone who has opened the app: a person with
no `IDENTITY` item gets no `ENC`, and with the `social` flag off the desk
never writes this table.

### Posts

| Item | PK | SK | Holds |
|---|---|---|---|
| Post **(since B3a)** | `POST#{postId}` | `META` | `authorId`, `sessionId`, `photoIds` (1–4, in order), `galleryPhotoIds` (those of them picked from the phone's gallery, since #108; copied from the photos when the post is written), `claimedCatId`, `proposalId`, `catId` (what is shown: the label, else the claim, else none), `text` (0–280), `regionId` (the area, only if the author shared it), `status`, `hiddenReason` (`proposal_rejected`, `reports`, `admin`, `banned`, `rejected`, `deleted`: its author deleted their account, B10a, and `authorId` and the index keys are gone), `hiddenAt`, `removedAt`, `likeCount`, `createdAt`, `visibleAt`; and, for the moment between an admin's decision and its being carried out (B8b), `modAction` (`hide` / `restore` / `remove`), `modReason`, `modBy`, `modAt`: the desk's API writes them, the events Lambda acts and removes them |
| Like **(since B3a)** | `POST#{postId}` | `LIKE#{userId}` | `at`. Written with the post's `likeCount` and the cat's `likes` in one transaction |

A post's `status`: `pending` (written, not yet checked) → `visible` |
`hidden` (waiting for an admin, or reported past the threshold) |
`removed` (by its author or an admin).

A post made with a new-cat proposal stays `pending` while the proposal is
`open`, whatever moderation says (D7: nothing about a new cat is public
before an admin approves). The events Lambda publishes it when the
proposal becomes `approved` or `merged`, under that cat, and leaves it
unpublished if the proposal is `rejected`. So a post is visible only
when all of these hold: its text passed, every photo passed, and it has
no open proposal.

Its index keys:

- `GSI1`: `AUTHOR#{authorId}` / `createdAt`. Always, so the author sees
  their own pending post.
- `GSI2`: `FEED#{yyyy-mm}` / `{createdAt}#P#{postId}`. **Only while
  visible.** Hiding a post removes these two attributes and it leaves
  every feed.
- `GSI3`: `CATPOST#{catId}` / `createdAt`. Only while visible and a cat
  is shown. The prefix is not `CAT#`, which is the dataset's
  photos-of-a-cat index on the other table and must never be confused
  with it.

### Cats, as the app sees them

| Item | PK | SK | Holds |
|---|---|---|---|
| Public counters | `CAT#{catId}` | `PUBLIC` | `posts`, `likes`, `lastSeenAt`, `lastFedAt`, `pop{yyyy-mm}` (**since B7b**: the cat's popularity in that month, one attribute a month, e.g. `pop2026-11`. Not a map: `ADD` cannot make an entry in a map that is not there yet, and a plain attribute needs no first write. Old months are left: twelve small numbers a year), `voteTotal`, `leaderKey`, `leaderName`, `lockedName` (an admin's lock; written by the desk's API since B4b, with `lockedBy` and `lockedAt`) |
| Name option **(written since B4a)** | `CAT#{catId}` | `NAME#{nameKey}` | `catId`, `nameKey` (the name cleaned and case-folded, so "Mango" and "mango " are one option), `name` (the first spelling suggested), `votes`, `suggestedBy` (absent on the admins' own name), `status` (`pending` / `live` / `rejected` / `removed`), `createdAt`. Removed by an admin (B4b): the desk's API sets `status` to `removed` with `removedFrom` (the status it had), `removedBy`, `removedAt`; the events Lambda then sets `votes` to 0, takes them off `voteTotal` if it was live, and deletes the votes that name it |
| Vote **(written since B4a)** | `CAT#{catId}` | `VOTE#{userId}` | `catId`, `userId`, `nameKey`, `at`. One per person per cat. From B5a until friends were removed (2026-12-02) also on `GSI2` as `FEED#{yyyy-mm}` / `{at}#V#{catId}#{userId}`, which made it a card in friends' feeds. A vote written since has no feed keys; one written before keeps them until it is moved or taken back, and the feed skips it |
| Feeding (D10) **(written since B7c)** | `CAT#{catId}` | `FED#{at}#{userId}` | `feedingId` (from the phone), `catId`, `userId`, `at`, `day`, `spotId` (one of `web/regions.json`'s feeding spots, or absent), `removed` with `removedBy` and `removedAt` (the desk's API only marks; the events Lambda follows) |

There is no grade item: nobody grades a cat (D9). GPA is worked out from
`pop{yyyy-mm}` when the cats are read (`grades` in `src/app/handler.py`;
`01-product.md`, "GPA"). The numbers are kept by the events Lambda
(`count_popularity`) from the same `ENC` items as "met", so a label that
corrects an encounter corrects the cat's popularity too.

`lastFedAt` is the newest feeding that has not been removed. Removing a
feeding re-reads the partition's last `FED#` item rather than trusting a
stored "previous" value.

`nameKey` is the name normalised (NFKC, case-folded, spaces collapsed),
so "mango" and "Mango " are one option.

A cat's description, usual region, coat and status are the admin's and
live on the cat's item in `bgucats-data` (below). The member API reads
them there and adds the counters from here.

**The cat's shown name** (`shown_name` in `src/common/polls.py`, since B2;
both APIs use it):
the admin's `lockedName` if set; else the poll's `leaderName`; else the
cat's `name` in the dataset; else nothing (D6).

### Proposals, reports, moderation

| Item | PK | SK | Holds |
|---|---|---|---|
| New-cat proposal **(since B6)** | `PROPOSAL#{proposalId}` | `META` | `proposerId`, `sessionId`, `nameIdea`, `about` (since 2026-12-02: what the person says of the cat, optional, 1–280 after cleaning like a post's text, absent when nothing was said; the desk shows it, and approving copies it to the new cat's `bio` in `bgucats-data`), `coat`, `regionId`, `traits` (`coat` and `traits` from `src/common/proposals.py`; `regionId` a campus place or `elsewhere`), `status` (`open` / `approved` / `merged` / `rejected`), `catId` (the result; an approved proposal's id **is** the new cat's id, so approving twice makes one cat), `decidedBy`, `decidedAt`. On `GSI2` as `PROPOSALS#{status}` / `createdAt` (the desk's queue), and on `GSI1` as `PROPOSER#{userId}` / `createdAt` (the proposer's own list) |
| Report **(written since B8b)** | `REPORT#{reportId}` | `META` | `reportId` (from the phone), `reporterId`, `targetType` (`post` / `user` / `avatar` / `name`, and `case` since H6), `targetId` (a post's id, a user's id, `{catId}/{nameKey}`, or a case's id), `targetOwnerId` (for a case, its reporter; absent once their account went), `reason` (`src/common/reports.py`), `note` (0–280, read by admins only), `status` (`open` / `actioned` / `dismissed`), `emailedAt` (the admins were emailed), `decision`, `decidedBy` (the admin, by email), `decidedAt`, `createdAt`. **On a case (H6, CA8)** also `case`: a map `{status, outcome, kinds, text, urgency, photoIds, createdAt}` (`reports.case_snapshot`), written by the member API with the report, for the desk, whose role does not reach `CASE#`; never the place. The events Lambda writes `case.status` and `case.outcome` again whenever the case's status or outcome changes (`refresh_case_reports`, found through `REPORTED#case#{caseId}`). A case is never hidden by reports; a `decision` of `remove` on one makes the events Lambda close the case as `false_report` (`close_reported_case`), as an admin's close does. On `GSI2` as `REPORTS#{status}` / `createdAt` |
| One report per person per target **(written since B8b)** | `REPORTED#{targetType}#{targetId}` | `BY#{reporterId}` | `reporterId`, `reportId`, `at`. Written with the report in one transaction; a second report by the same person on the same thing writes nothing. Counting the partition gives "different people who reported this": at three, a post hides itself |
| Moderation run | `MOD#{kind}#{subjectId}` | `RUN#{at}` | `policy`, `model`, `mode`, `answers` (each question's probability), `outcome` (`pass` / `flag` / `block` / `error`), `acted`, `human`, `humanBy`, `humanAt`, `tokens`, `ms`. On `GSI2` as `MODQ#open` / `at` while it waits for an admin, then `MODRUN#{yyyy-mm}` / `at` |

`kind` is one of `POSTTEXT`, `NAME`, `PROPNAME`, `DISPLAYNAME`,
`USERNAME`, `AVATAR`, `PHOTO`.

### Cases

A cat that is hurt or sick (`docs/app-plan/09-cases.md`, H1). Written
by the member API since H1's second piece (#193); status changes,
outcomes and messages since the third (#200); since H6 (#235) by every
member, with "I'm going", "The cat is OK" and the reporter's delete.

| Item | PK | SK | Holds |
|---|---|---|---|
| Case **(since H1)** | `CASE#{caseId}` | `META` | `caseId` (a ULID from the phone: the same request again answers the same case), `reporterId`, `sessionId` (the reporter's own app encounter: a case always has one behind it, CA3, and writes nothing to `bgucats-data`), `photoIds` (1–6 of that encounter, in order), `galleryPhotoIds` (those picked from the phone's gallery, copied from the photos), `kinds` (one or more of `src/common/cases.py`'s `KINDS`, in that order), `text` (0–280, cleaned like a post's), `urgency` (`now` / `today` / `wait`), `canStay` (`stay` / `back` / `no`), `catId` (a cat that exists, or null), `status` (`sent`, `seen`, `going`, `closed`: forward only, each write conditional on the status read; since H6 `seen` is set by the first member other than the reporter who reads the case's page, `going` by the first "I'm going", `closed` by the second "The cat is OK" or an admin; and `deleted` when its reporter deleted it, below), `history` (a list of `{status, at, by}`, one entry per change; members other than admins are shown `status` and `at` only), `outcome` (null until closed, then one of `src/common/cases.py`'s `OUTCOMES`; `ok` since H6), `closedAt` (since #200), `createdAt`; `goingBy` and `okBy` (since H6: string sets of the user ids who said "I'm going" and "The cat is OK"; absent when empty; added and taken back with `ADD` and `DELETE`; the reporter is never in `okBy`, and the write that adds the second id closes the case with outcome `ok`, conditional on the status and on `okBy`'s size); `deletedAt` (since H6: when its reporter deleted it); `place` (since #208, CA3; absent when the phone sent none): a map `{lat, lon, accuracyM}`, the exact place the phone gave, stored as sent while the case is open and shown only in an admin's view (H6: not yet to other members, a rule of `CLAUDE.md`), never in the reporter's own or in a log line. The write that closes the case rounds `lat` and `lon` to three decimals and removes `accuracyM`, in the same conditional write; so does the events Lambda when the reporter deletes their account while it is open. The encounter keeps its own rounded place as before; nothing in `bgucats-data` changes. On `GSI1` as `CASESBY#{userId}` / `createdAt` (the reporter's own list) and on `GSI2` as `CASES#{status}` / `createdAt` while open and `CASES#closed` / `closedAt` once closed (every member's lists: open by urgency and age, closed newest first). **Deleted by its reporter (H6):** the item stays as a tombstone with `status` `deleted`, `deletedAt`, on `GSI2` as `CASES#deleted` / `deletedAt` (off every list; still found by status for deleting an account) and on its `GSI1` entry (filtered out of the reporter's list); `place`, `goingBy` and `okBy` are removed in that one write, and its messages are deleted after it. Every route answers it 404 `gone`; `reporterId` stays so the same call again answers the same. Since H4 (#214) its stream change reaches the events Lambda (`src/events/filters.json`), which tells the volunteers (since H6, 2) and the admins of a new case and the reporter of "going" and the close, never of `seen` (`tell_case`); a delete tells nobody, and its own writes to a case for deleting an account change no status and tell nobody. Since H6, 2 the events Lambda also closes a case as `false_report` when an admin answers `remove` to a report on it (`close_reported_case`, the same writes as the member API's close, the reporter's count and stop included; its history entry names the admin's account, or `admin` when they have none in the app), and that close is told to the reporter like any other. When the reporter deletes their account the case stays, as a report does: `reporterId` and the `GSI1` keys go, `by` in its history names `deleted`, and its `place` is rounded; any other member's deleted account names `deleted` in the `by` of their changes and leaves `goingBy` and `okBy` |
| Message on a case **(since #200)** | `CASE#{caseId}` | `MSG#{messageId}` | `messageId` (a ULID from the phone: the same one again is the first message), `caseId`, `authorId`, `from` (`reporter` / `member` since H6, `responder` before it; kept when the writer's account goes), `text` (1–280, cleaned like a post's), `at`. Written only while the case is open (a condition on the case in the same transaction). Read with the case, oldest first (by `at`). On `GSI1` as `CASEMSGBY#{userId}` / `at` (a person's own messages, for deleting an account). When the writer deletes their account the message stays, as their case does: `authorId` names `deleted` and the `GSI1` keys go. Since H4 (#214) a new message reaches the events Lambda, which tells the other side (`tell_case_message`). Deleted by the member API when its case's reporter deletes the case (H6) |
| The number to call **(since H1)** | `SETTINGS#cases` | `META` | `number` (up to 40 characters of digits, spaces, `+`, `-`, `(`, `)`; it may be a person's phone, so it is never in code, Terraform or a log line), `label` (who answers, up to 60), `setBy` (the admin's email), `setAt`. Written by the desk's API (`PUT /api/cases/settings`, with `UpdateItem` only: clearing removes `number` and `label`); read by both APIs. While it has no `number`, no case can be opened (`not_ready`, CA4) |

The rate counters are the usual `RATE#{userId}#cases#{day}`: three cases a
day per person (CA8); and `RATE#{userId}#messages#{caseId}#{day}`: thirty
messages a day per person per case (#200), deleted with the account by
the events Lambda, which finds the cases through `CASEMSGBY#`.

The desk's role reaches only the partitions listed in
`infra/main/admin_api.tf` (`tests/admin/test_admin_role.py`); `SETTINGS#*`
is one of them since #199, with `GetItem` and `UpdateItem` only, so the
desk's `GET` and `PUT /api/cases/settings` work once that change is
deployed.

### Limits

| Item | PK | SK | Holds |
|---|---|---|---|
| A person's counter for an action | `RATE#{userId}#{action}#{bucket}` | `META` | `count`, `expiresAt` |
| Decision 1 use today (K3) | `SPEND#{yyyy-mm-dd}` | `DECISIONS` | `calls`, `tokens`, `expiresAt` |
| Pushes sent to a person today **(since B9)** | `USER#{id}` | `PUSHED#{yyyy-mm-dd}` | `count` (at most five), `sent` (a set: the key of each notification, so a change delivered twice is told once), `expiresAt` (three days on). The day is UTC's. A case's notifications (H4, #214) are added to `sent` and not to `count`: outside the cap, still once |

## Who may write what

Enforced by each Lambda's own role in `infra/main`, under the ceiling of
the permissions boundary in `infra/bootstrap`:

| Lambda | `bgucats-data` |
|---|---|
| ingest | get, put, update and delete items |
| process | get, put and update items (it writes photo and `SHA#` items); query GSI1 |
| admin API | items of the table and its indexes |
| sign-up trigger | get one item (it reads `ADMIN#{email}`); its own role, so a trigger Google can cause to run cannot write |
| beacon | update `TRAFFIC#` items only (an IAM condition on the key) |
| events (since #135) | deleting an account: query GSI1 and GSI2, get `SESSION#` items, update only `submittedBy`, `startedBy`, `pickedBy` and `GSI2SK` (an IAM condition on the fields), delete `ADMIN#` items (a member's, on a condition in the code) |
| the deploy role | `ADMIN#` items only, for the bootstrap admin |

| Lambda | `bgucats-social` |
|---|---|
| events (since F3) | reads the stream; since B3a publishes a post (its status and feed keys, and `CAT#` / `PUBLIC` `posts` and `lastSeenAt`); since B10a deletes an account: every item in its `USER#` partition, its lookups, its likes, votes, feedings, ties and rate counters, and clears it from posts, proposals, name options, reports and (since H1) cases and their messages (#200). Query, never Scan: its role has none |
| app, the member API (since F4) | items of the table and its indexes: the account (`IDENTITY#`, `USER#` / `PROFILE`, `USERNAME#`, in one transaction; `INVITE#` too until friends were removed, 2026-12-02), the terms; since B3a posts as `pending`, likes, removal, and the cat's counters that a like or a removal changes; since H1 cases (`CASE#`, with their messages since #200, and the count and stop of false reports on the reporter's `PROFILE` in the same transaction), and it reads `SETTINGS#cases` |

The member API (`bgucats-app`, since F4) **reads** `bgucats-data` (the
allowlist today; cats and photos from B2) and never writes it:
`tests/app/test_app_role.py` reads its policy in `infra/main/app_api.tf`
and fails on any write to the dataset. The events Lambda will read it the
same way.
