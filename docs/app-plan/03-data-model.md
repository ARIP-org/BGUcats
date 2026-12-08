# The data model

Two tables. `bgucats-data` is the dataset and stays as spec §6.3 and
`infra/main/dynamodb.tf` describe it; this plan adds two fields and one
item to it, all written by the existing API. `bgucats-social` is new and
holds everything people do in the app.

`docs/data-model.md` lists every key of both tables, the existing one
taken from the code and kept true by `tests/test_data_model_doc.py`, the
social one since F3 created it.

## The rule that shapes everything

**A person's cat tag is a claim. A label is an admin's.**

| | Written by | Lives in | Means |
|---|---|---|---|
| `SESSION.catId` | an admin, in the desk | `bgucats-data` | this encounter is this cat: the dataset's truth |
| the pick | the person, in the capture flow | `bgucats-data` (`SESSION#{id}` / `PICK`), as today | what they answered to "which cat?", scored against the label |
| `ENC.claimedCatId`, `POST.catId` | derived from the pick, corrected by the label | `bgucats-social` | what the app shows and counts |

The app shows the claim at once and follows the label when one exists.
Recognition templates, exports and the model's score never read a claim.
The open-set rule holds: a wrong "new cat" from a person costs an admin
one merge, and a wrong "it's Simba" from a person never enters the
dataset.

## `bgucats-social`

Its items and keys are in `docs/data-model.md`, "bgucats-social", since
the table was created (F3). This file keeps what is not a list of keys:
the rules, the transactions, the invariants.

## Added to `bgucats-data`

Written only by the existing API (`src/admin/`), never by the member API.

- **On a cat's item:** `bio` (public, at most 280 characters, the
  admin's) and `usualRegionId`. `adminNotes` and anything else not listed
  as public in `04-api.md` is never sent to a member.
- **`SESSION#{sessionId}` / `RERANK#{version}`:** the re-rank's result
  for an encounter, beside `PREDICTION#{version}` and `PICK`
  (`07-rerank.md`).
- A pick's `choice` may be `new`, for a proposal.

Nothing about a photo, a session or a label changes shape.

## Writes that must be all-or-nothing

Each is one `TransactWriteItems`. A transaction is authorised by the
ordinary item actions, which the roles already have.

| Action | Items, and the condition that makes a retry harmless |
|---|---|
| First sign-in | put `IDENTITY` (must not exist) + put `USER` + put `USERNAME` (must not exist); + put `INVITE` until friends were removed (2026-12-02). If `IDENTITY` exists, read it and return that user |
| Choosing a username | put the new `USERNAME` (must not exist) + delete the old + update `USER` |
| Like | put `LIKE` (must not exist) + add 1 to `POST.likeCount` (post must be visible) + add 1 to the cat's `PUBLIC.likes`. Already liked → success, no change |
| Unlike | delete `LIKE` (must exist) + subtract 1 from both |
| Vote | put `VOTE` (its `nameKey` must still be what was read) + subtract 1 from the old option + add 1 to the new (must be `live`, or `pending` and the voter's own) + adjust `voteTotal` |
| Take a vote back | delete `VOTE` (same condition) + subtract 1 |
| Suggest a name | put `NAME` as `pending` (must not exist) + the suggester's vote for it, as above. If it exists: just the vote |
| Block | put `BLOCK` + `BLOCKEDBY` (+ delete both `FRIEND` items, until 2026-12-02) |

**Friends were removed on 2026-12-02,** by the owner's decision: no
invite link, no friend request, no friends list, no friend's mark, and
no friends' votes in the feed. The two transactions that made friends
(an invite link, and a request accepted, which was never built) are gone,
and nothing writes a `FRIEND` or `INVITE` item. One left from before is
read by nothing, and deleted with its person (below). What replaces the
friends list is a global top of members (`claude/social-top`).

**Kept by the events Lambda, not by the request:** a cat's `posts` and
`lastSeenAt`, the poll's `leaderKey` and `leaderName`, everything under
`STATS`, `MET`, `BADGE`. They can be a second or two behind and can be
recomputed from the items they summarise. The plan includes a recount
script per counter (B7), because `docs/notes.md` already records what a
stored count that was wrong once does.

## Reading: what the indexes are for

| Index | Partitions | Serves |
|---|---|---|
| `GSI1` | `AUTHOR#{userId}` | my posts, a person's posts |
| `GSI2` | `FEED#{yyyy-mm}` | the feed: posts, newest first, month by month (and friends' votes, until 2026-12-02) |
| | `ENTITY#USER` | the desk's list of people |
| | `PROPOSALS#{status}`, `REPORTS#{status}`, `MODQ#open` | the desk's queues |
| | `MODRUN#{yyyy-mm}` | moderation, measured |
| `GSI3` | `CATPOST#{catId}` | a cat's recent posts |

**Building a page of the feed** (`GET /feed`):

1. Read the caller's block ids and blocked-by ids (one query on
   `USER#me`, for the life of the request).
2. Query `FEED#{month}` backwards, 50 items at a time, into older months
   when one runs out. Stop at 20 cards or after 6 queries.
3. Drop anything from a person in either block list.
4. Skip a vote: a vote cast before 2026-12-02 is still in the index, from
   when friends' votes were folded into one card per cat ("Daniel and
   Noa voted…"). No vote is written there since friends were removed.
5. One batch read for "did I like these", one for the authors' names and
   avatars. Cats come from the cat list the Lambda already holds.
6. Photo addresses are built from the photo ids
   (`derived/{photoId}/medium-1024.webp`, spec §6.1: any location from an
   id without a lookup) and signed.
7. `regionId` is sent only to the author (and to the author's friends,
   until 2026-12-02).
8. The cursor is the last key read, opaque to the client.

The feed is read from an index, and an index can lag
(`docs/notes.md`, "DynamoDB"). So a person's own new post is shown from
the phone's memory at once and is not expected in the next feed read;
nothing is decided on an item's absence from a list.

## Invariants

Each of these gets a test.

1. The member API's role cannot write `bgucats-data`. (An IAM test in
   `tests/checkplan`, on the planned policy.)
2. No response to a member contains another person's `email` or `phone`,
   or a cat's `adminNotes`.
3. A post that is not `visible` has no `FEED#` and no `CATPOST#` keys.
4. A post's photos belong to the post's session, and the session belongs
   to the author. Checked against `bgucats-data` when the post is made.
5. A `BLOCK` item never exists without its mirror (nor did a `FRIEND`
   item, while friends were written; a `FREQ` never was).
6. One `VOTE` per person per cat; the options' `votes` sum to
   `voteTotal`.
7. A name is `live` only after a moderation run passed it or an admin
   approved it.
8. `STATS` and `MET` are what the person's `ENC` items add up to. The
   events Lambda recounts them from all of a person's encounters on every
   change (a few hundred items at most), rather than adding and
   subtracting, so a change delivered twice, late or out of order still
   leaves the right numbers. (The plan first kept an `ENC.counted` field
   for adjusting; B3b found the recount simpler and safe to repeat.)
9. A person in `deleting` or `banned` writes nothing.
10. A post with an open proposal is never visible, and a proposed cat is
    in no member's cat list until an admin approves it (D7).
11. A cat's `pop` equals what its counted encounters give, so a recount
    reproduces every GPA.

## Deleting an account

**Built in B10a (2026-11-23) and B10b (2026-11-25).** `DELETE /me` sets
`status = deleting`, keeps the token's `cognito:username` on the profile
(`cognitoUser`: Cognito names a Google user `Google_…`, which nothing
else in the tables holds) and answers; it also deletes the profile photo's
objects (step 6), because the events Lambda has no access to the bucket,
and lists every cat's id on the profile (`deletingCats`), because the
events Lambda cannot read the dataset where cats are listed. The events
Lambda does the rest (`delete_account` in `src/events/handler.py`), one
step per change: each step ends by moving `deletionStep` on, and that
change comes back through the stream to start the next. Every step is
safe to repeat, so a step stopped half-way is run again by the mapping's
retry and finds its finished part done
(`tests/app/test_delete_account.py`).

1. Sign the person out everywhere (`AdminUserGlobalSignOut`: their
   refresh tokens stop working) and delete the Cognito user
   (`AdminDeleteUser`), before any item is touched (B10b,
   `sign_out_everywhere`). A user already gone is done, so the step runs
   again safely; any other failure of Cognito leaves the account at this
   step for the mapping to retry. An ID token already handed out is good
   for up to an hour (API Gateway does not ask Cognito): while the job
   runs it is answered `gone`, and after, it would make a new, empty
   account if the address were still admitted; a member's allowlist item
   goes in step 7, so under the allowlist policy it is refused until an
   admin adds the address again. A profile with no `cognitoUser` (marked before B10b) skips
   the step and says so in the log.
2. Posts: set `removed` (`hiddenReason = deleted`), which drops them from
   every index, and their cat's counters are taken back; `authorId` and
   `GSI1` go too, so the post no longer names its author. The likes
   others gave them are deleted, each as an unlike. Proposals stay for
   the desk, with `proposerId` and `GSI1` removed.
3. Likes and votes: delete, with the same counter transactions as an
   unlike and a vote taken back. Names they suggested stay as options
   with no suggester. Their feedings are deleted, and each cat's "last
   fed" follows (`count_feeding`). No index lists a person's likes, and
   the Lambda's role has no Scan: every listed person's posts are looked
   at, which is thousands of reads at most on one campus. A post whose
   author was deleted has no likes left (step 2), so none is missed.
4. Blocks, and any friendship left from before 2026-12-02: delete with
   their mirrors.
5. Reports the person made stay, with the reporter id cleared and their
   one-per-person `REPORTED#…/BY#` item deleted; reports about their
   things lose `targetOwnerId`, and one about the person or their photo
   names `deleted`.
6. Devices, badges, counters, `MET`, `METM`, `ENC`, feedings, pushes:
   delete, after taking what they gave each cat's popularity off it.
7. The dataset (#135; the owner's choice, 2026-11-26, of the events
   role clearing it itself): the person's app encounters, found by
   address through GSI2 (`ENTITY#ENCOUNTER` / `{email}#…`), lose
   `startedBy`, and their `GSI2SK` becomes `deleted#{startedAt}`, last, so
   a run stopped half-way finds the encounter again; their photos lose
   `submittedBy`, also in a session a merge moved them to (`mergedInto`);
   their pick loses `pickedBy`. Each write is on the condition that the
   field still holds the address. Their allowlist item `ADMIN#{email}`
   is deleted if its role is a member's (`user`, `collaborator`); an
   admin's stays, and the bootstrap admin's is Terraform's. The role may
   update only those fields of the dataset, read only its sessions and
   two indexes, delete only `ADMIN#` items, and gets nothing back
   (`infra/main/events.tf`; `tests/events/test_events_role.py`).
8. `USERNAME`, `INVITE` (on an account made before 2026-12-02),
   `IDENTITY` (each only while it still names this person), the rate counters of the last four days, a last sweep of the
   partition for anything written while the job ran, and last the `USER`
   item. `PHONE` is not written by any route yet (D5): the milestone that
   writes it adds it here.

While an account is `deleting`, or once its profile is gone, the events
Lambda counts, awards and tells it nothing (`_being_deleted`), so a late
change cannot write a piece of it back.

What stays, per D14's answer: the sessions, photos and picks in
`bgucats-data`, with no address on them since step 7, and with the
`IDENTITY` and `ENC` items gone nothing in the app's table links them to a
person. **One link is left:** `submitterHash` on each app session and
photo, and its `SUBMITTER#` item, is a hash of the address, unsalted for
the app (`_app_submitter_hash` in `src/admin/handler.py`), so anyone who
knows the address can find what it sent. The stats page counts
contributors by it; replacing it is listed in `docs/app-backlog.md`. The
member API still never writes the dataset (README rule 7): the events
Lambda does, for this one step. If D14 is answered otherwise, step 2 also
rejects the person's unlabeled sessions through the desk's existing
reject, which deletes the objects and their versions.

## Seeding

`scripts/seed_campus.py` makes the made-up campus for staging, the local
app and the tests. F3 extends it with a dozen people, posts
with descriptions, votes, a proposal, a flagged item and a report, all
through the real routes, the way it seeds cats today
(`docs/notes.md`, "A seed that goes through the front door is the best
first test").
