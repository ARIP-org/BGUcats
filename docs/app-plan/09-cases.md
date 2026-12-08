# Cases: a cat that needs help

Written 2026-11-29 from what the owner said that day. **The owner
answered CA1–CA11 on 2026-11-30 by taking every recommendation,** and
**changed the shape on 2026-12-01** (CA1, CA3, CA7, CA11, CA12, CA13 in
`DECISIONS.md`): there is no small circle and no list of responders.

**Cases, as the owner put it on 2026-12-01:** any signed-in member opens
a case. Whoever has turned case alerts on (a volunteer) is told, once.
Every member can see every open case in full, the exact place included.
It closes when two people say the cat is all right, or an admin closes
it; its reporter may delete it. "It's like getting people notified and
gathering the volunteering force."

H1 to H4 were built for the circle and the responders, and most of them
stays (the form, the case, its history and messages, the exact place,
push, "nobody has looked yet"); H6 and H7 below turn them into this
shape. What is still the owner's is a step, not a decision (O21: the
number to call); it comes before the drill, not before the code.

## What the owner asked for

- Someone who meets a cat and photographs it is offered to open a
  **case** when the cat is hurt or sick.
- A case can also be opened **on its own,** without an encounter: where
  the cat is, photos, what is wrong.
- **Moderation** is part of it.
- A case goes to people who can act, and in the end to **the
  authorities** who are told about injured animals.
- It is a **beta for a very small circle,** for a long while, and does
  not reach production fast. (Since 2026-12-01 there is no circle: every
  member of the app, which is itself still a small beta.) "This particular function has to be
  reliable. People have to see the result when they do this."

## The one thing to understand

**A case is a promise.** Opening one tells a person that someone will
look. If nobody does, the app has taught them it is useless for the one
thing that matters most, and a hurt cat waits while its reporter
believes help is coming. That is worse than no feature.

So the feature is built around the loop being closed, not around the
form:

1. **The reporter always sees where their case is:** sent → seen by a
   person → someone is going → closed, and how it ended.
2. **Every case is seen by a person within a stated time,** or the app
   says plainly that nobody has, and tells the reporter what to do
   instead (a number to call, CA4).
3. **It widens only when its numbers say the loop closes** (CA10): how
   long until a person looks, and how many cases end with an outcome.

The app never says "help is on the way" unless a person said it.

## Who acts: everyone, and volunteers are told

**Every signed-in member** can open a case, see every open one in full,
say "I'm going" and say "The cat is OK" (the owner, 2026-12-01; CA1,
CA7). Nobody is named in advance; there is no list of responders and no
mark on a person.

A **volunteer** is a member who has turned on "Tell me about cats that
need help" in Profile (CA13). A volunteer gets one push for every new
case (below). The switch is the person's own, off until they turn it on,
and they can turn it off at any time.

An **admin** can do all of that, and closes a case alone, with any
outcome, a false report included (CA12).

*Superseded, kept for the record (CA1, 2026-11-30): a responder was a
mark on a user, set by an admin, opening the cases list.*

**Outside bodies come later** (CA6). An unannounced stream of reports
from an unknown app is worse than none: it trains whoever receives it to
ignore the sender. A body is added only after someone there has agreed
to receive cases, in a form they chose. In the beta, an admin forwards
a case by hand when it needs one; the app forwards nothing by itself.

**The app is not an emergency service,** and the form says so, with the
number to call when it is one (CA4). The number is a setting of the
account, kept in the table and set from the desk, never in the code or
the repository (it may be a person's phone). With no number set, the
form does not open: the flag stays off until O21 is done.

## Where a case starts

- **From an encounter.** On the result screen after "Done" (and after a
  scan), one quiet line: "Does this cat look hurt or sick?" It opens the
  form with the encounter's photos and place already in. Recommended
  (CA2): a line, not a question asked after every encounter. Almost
  every cat is well, and a question asked every time is soon dismissed
  without being read, which is exactly when it matters.
- **On its own.** "A cat needs help" beside "Scan a cat". The
  same form, with the camera and the phone's location.
- **From a post the model held.** Moderation already asks of every
  photo whether it shows a serious injury (`graphic`,
  `06-moderation.md`), and says that answer is something the people who
  care for the cats want to know. When it holds a post for that, the
  poster is offered a case.

A case **always has an encounter behind it** (recommended, CA3). One
started on its own opens an encounter first, through the same outbox,
in the same write order as Capture. So its photos reach the dataset like
any other, labeled later like any other, and none of Capture's
guarantees (IDs minted on the phone, retries, nothing lost offline) has
to be built twice. The member API still never writes `bgucats-data`
(`README.md`, rule 7): the encounter goes through the existing API, as
the scan flow's do, and the case is an item of its own in
`bgucats-social` that points at it.

## What a case holds

| What | Why | Who sees it |
|---|---|---|
| Photos, one to six | whoever goes must recognise the cat and judge how bad it is | every member (CA7) |
| **The exact place,** with its accuracy, from the phone at that moment | 100 m is a football field; the cat is under one bush | every member, **while the case is open** (CA3, 2026-12-01) |
| What is wrong: hurt or bleeding, limping, eyes or nose, very thin, not moving, a kitten alone, other; and up to 280 characters | whoever goes decides what to bring | every member |
| How urgent, in the reporter's eyes: now, today, can wait | the order of the list | every member |
| Whether the reporter can stay with the cat, or come back | someone going may need them to point | every member |
| Which cat, if known: the encounter's guess or the reporter's pick, an admin's label above both | its history; "this one again" | every member |
| Who reported it | to reply; to stop abuse | **admins only** (recommended: with the exact place shown to every member, a name beside it says where that person stood a moment ago); others read "a member" |
| Who said "I'm going", and "The cat is OK" | so people do not all go, and so the reporter knows | every member, by their name in the app |
| Every change of status, with when | the reporter's view, and the numbers | every member; who made it, admins |
| How it ended: the cat is OK (two people, or an admin), taken to a vet, treated on the spot, not found, already cared for, not needed, a false report (an admin's) | the loop is closed only with an outcome | every member |

**The exact place is new.** `CLAUDE.md` rounds every stored location to
about 100 m so that it cannot reveal where a contributor stood. A case
needs the spot itself. The **encounter keeps its rounded place,** as
every encounter does, and only the case item holds the exact one, **seen
by every member while the case is open** (the owner, 2026-12-01; it was
responders and admins), and **rounded like any other when the case
closes or is deleted.** The form says so before it is sent:
recommended words, "Everyone in the app will see exactly where this
is, until the case is closed." The pull request that shows it to every
member edits that rule in `CLAUDE.md` in the same change (P3).

Not collected: the reporter's phone number. People talk on a case in
short messages (CA5, built): recommended since 2026-12-01, **every
member who can see the case may write on it**, up to 280 characters and
30 a day per person per case, as built; the reporter's messages read
"the reporter", others' carry the writer's name in the app. Nobody's
number is shown to anyone.

## Who sees a case

**Every signed-in member,** in full, while it is open (the owner,
2026-12-01, CA7): a list of the open cases, the most urgent first, and
each case's page. Not the feed and not the public (recommended: a case
is a call for help, not a post). Not everyone is notified: only
volunteers (CA13). A closed case stays readable, its place rounded. A
cat's page might later say "under care", or keep a health history; that
is a decision for after the beta.

## How a case ends (CA12)

- **"The cat is OK":** a button on an open case. When **two different
  people** other than its reporter have tapped it, the case closes as
  "the cat is OK" (the owner: "2 people is enough"). Recommended: one tap
  per person, taken back while the case is open; the reporter's own tap
  does not count, and the reporter is told when it closes.
- **An admin** closes a case alone, with any outcome: the cat is OK,
  taken to a vet, treated on the spot, not found, already cared for, not
  needed, a false report.
- **"I'm going":** any member says so (recommended), so people do not all
  go, and the reporter is told that someone is. It moves a `sent` or
  `seen` case to `going`; several may say it.
- **The reporter deletes** their own case at any time: it leaves every
  list and its exact place is erased in the same write. Its encounter and
  photos stay, as any encounter's do.
- **Seen:** the first time a member other than the reporter opens the
  case, it is `seen`, by itself (recommended): "nobody has looked yet"
  then means what it says.

## Moderation

A case is seen by every member, not by the public, so the dangers are
not quite a post's. They are false or prank reports, volunteers' time
worn away, someone lured to a place, and photos of people. Recommended
(CA8, as changed on 2026-12-01):

- **Any signed-in member** can open a case (the owner, 2026-12-01).
- **Three cases a day per person.**
- **An admin** closes a case as **a false report.** Two from one person
  stop that person's cases until an admin looks.
- **Report** on a case, as on a post, for a case that should not be
  there; it goes to the admins.
- **A bleeding cat is the point here, not a reason to hold.** The
  `graphic` question that holds a post from the feed must never hold a
  case.
- **Nothing leaves the app unchecked.** Before a case goes to an
  outside body, a person reads it, and its photos pass the check for a
  person's face (M4).

## The flag, and no circle

**The `cases` flag of the account** turns the whole feature on or off,
as `social` does (`02-architecture.md`, "Flags"): on in staging, off in
production until the owner says. There is **no mark per person** any
more (the owner, 2026-12-01, CA11): `casesMember` and `casesResponder`
are retired. `casesStopped` (two false reports) stays.

## Where it runs

**Staging breaks by design.** Every merge deploys it, and nothing there
is promised to stay up. A drill can run on staging; a real hurt cat
should not depend on it. Real cases need production, whose first
promote (O3) the owner postponed to L3, and the iPhone app, which is
built against staging today (`native/swift/BGUCats/Site.swift`).

Recommended (CA9):

1. **Drills on staging:** made-up cases, volunteers practising,
   the loop timed. No real cat depends on them.
2. **Real cases in production,** once production has had its first
   promote and the iPhone app has a build that talks to it. That moves
   part of L3 earlier, for this one feature, with
   `signup_policy = allowlist` still keeping everyone else out.

## Telling the volunteers

A case nobody hears about is a case nobody sees. **One push to every
volunteer** (CA13), and to the admins, for each new case, never to its
reporter (B9 is built; the phone's half is N2, and Apple's key is O7,
neither done). **No second push and no reminder** (the owner, 2026-12-01,
#215): nothing in the project runs on a clock, and none is added for
this. The reporter is told when someone says "I'm going", and when the
case closes.

If nobody has looked within **two hours,** the reporter's page says so
plainly, with the number to call (CA4). That needs no clock: it is
worked out whenever the page is read (`waiting.overdue`, built in H4).

Email or SMS would be a new kind of AWS resource (SES, or SMS through
SNS): the owner's decision, and not needed for the beta. Push costs
nothing.

## What it costs

A few items in the existing table and photos in the existing bucket;
push is free. **No new kind of AWS resource** in the beta.

## The numbers that let it widen

Over the beta's real cases (CA10 sets them; recommended):

- **how long until a person looks:** under an hour, in nine cases out
  of ten;
- **how many end with an outcome:** all of them, within a week;
- **at least twenty real cases** before cases widen (there is no circle
  since 2026-12-01: widening means production, and more people).

## Milestones (CA1–CA11 answered 2026-11-30)

| ID | What | Needs |
|---|---|---|
| H0 | **The owner's part** (O21): the number to call; a few volunteers for the drill | before H5, not before the code |
| H1 | **The backend** (built for the circle and responders; H6 reshapes it): cases, the circle and responder marks, status changes, outcomes, limits, messages, the number as a setting; the exact place rounded at close. Edits the location rule in `CLAUDE.md`, so that part is in the owner's lane | CA1–CA11 (answered) |
| H2 | **The reporter's side** in the iPhone app: the form, from an encounter and on its own; a case's page with its status | H1 |
| H3 | **The responders' side** (built; H7 opens it to every member): the list, a case's page with the exact place (opens in Maps), status and outcome | H1 |
| H4 | **Push** (the reminders dropped, #215) | H3; B9 on; N2; O7 |
| H6 | **Open to every member** (the owner, 2026-12-01), the backend: no circle and no responders (the `cases` flag alone); the volunteers' switch and one push to each; every member's view of the open cases, the exact place included (edits `CLAUDE.md`'s rule, so that part is in the owner's lane); "I'm going" by anyone; "The cat is OK", closing at two people; an admin's close; the reporter's delete, which erases the place; Report on a case; the reporter hidden from members; messages from every member who sees it | CA1, CA3, CA5, CA7, CA11–CA13 |
| H7 | **The same in the iPhone app:** the cases list for every member, the switch in Profile, "I'm going", "The cat is OK", "Delete my case", the warning on the form | H6 |
| H5 | **The drill on staging,** timed, then the owner's call on production | H2–H4, H6, H7; O21 |
| later | outside bodies; a cat's health history; "under care" on a cat's page | the beta's numbers |

**Progress.** H1, first piece (2026-11-30, #187): the two marks
(`casesMember`, `casesResponder`) on a person's profile, set from the
desk's People screen (`PUT /api/people/{id}/cases`), `cases: {member,
responder}` in `GET /api/v1/me`, and `src/common/cases.py`, which every
later cases route asks. The desk's Lambda reads the `cases` flag from a
`FLAGS` variable, which Terraform gives it since #192
(`infra/main/admin_api.tf`, the same value as the member API's): with the
flag on, as in staging, the People screen shows the switches.

H1, second piece (2026-11-30, #193): **a person in the circle opens a
case and sees where it is.** The number to call is one item
(`SETTINGS#cases`), set from the desk's People screen (`GET` and `PUT
/api/cases/settings`) and never logged; the member API has `GET
/cases/info`, `POST /cases`, `GET /cases/mine` and `GET /cases/{id}`
(`04-api.md`, "Cases"), all 404 to anyone outside the circle. A case
(`CASE#{id}`) points at the reporter's own encounter and one to six of
its photos, stores no place, starts `sent` with a history of one entry,
is refused (`not_ready`) while no number is set, and three a day is the
limit. Moderation asks nothing of it. Deleting an account treats a case
as a report: it stays, with the reporter cut out of it. Its stream
change reaches no Lambda. The last thing in `infra/main` (the owner's
lane) between this and staging, after the desk's Lambda got `FLAGS`
(#192, above), was that the desk's role did not reach `SETTINGS#*`, so
DynamoDB refused setting the number. Since #199 it does
(`infra/main/admin_api.tf`, held by `tests/admin/test_admin_role.py`;
Get and Update only, as before). The member API's role was never limited
by key, so it already reached `SETTINGS#cases` and `CASE#*`. What remains
before a case can be opened on staging is the owner's: merging #199, then
setting the number from the desk (part of O21). Until then `GET
/cases/info` says not ready.

H1, third piece (2026-12-01, #200): **the responders' side, and the loop
closing,** all in the member API. A responder (`casesResponder`, or an
admin with the flag on) lists the open cases, `now` first, then `today`,
then `wait`, the oldest first within each, and the closed ones newest
first a page at a time (`GET /cases?state=`); reads any case with who
reported it, who made each change and how many of the reporter's other
cases were false reports; and moves it on (`PUT /cases/{id}/status`):
forward only, conditional on the status read, so two responders racing
get one 409 `changed`, and `closed` with how it ended. Nothing else ever
moves a case. The reporter sees each change and the outcome, still
never who. A second case of one person closed as `false_report` stops
their cases in the same transaction (`casesStopped`, CA8): `POST /cases`
is 403 `stopped`, `GET /cases/info` says so, and the desk's People
screen shows it with "Lift". Lifting keeps the count, so the next false
report stops them again. The reporter and the responders talk on an
open case in messages of up to 280 characters (CA5; `CASE#{id}` /
`MSG#{messageId}`, 30 a day per person per case), read with the case.
Deleting an account treats them as their cases: they stay, with the
writer `deleted`; a responder's changes of status name `deleted` too.
Nothing new reaches the events Lambda. Next: the exact place (the
owner's lane), the reminders and push (H4), and the iPhone app's
screens (H2, H3).

H1, the exact place (2026-12-01, #208; the owner's lane, CA3): **a case
holds where the cat was seen, for responders, while it is open.** `POST
/cases` takes an optional `place`, `{lat, lon, accuracyM}` from the phone
at that moment (latitude and longitude in range, the accuracy more than
0 and at most 5 km; anything else is 400, and the error never repeats
what was sent). It is stored on the case as sent, not rounded, and
given only in a responder's view (an admin is one): never in the
reporter's own, in `GET /cases/mine`, in any other answer, or in a log
line. The write that closes the case rounds it to three decimals and
drops the accuracy, in the same conditional write; a closed case gives
responders the rounded place. When the reporter deletes their account
while the case is open, the events Lambda rounds it at once, in the
write that cuts them out: it is where they stood, and they are gone. The
encounter keeps its own rounded place; nothing in `bgucats-data`
changes. `CLAUDE.md` says the one exception where it says places are
rounded. Next: the reminders and push (H4), and the iPhone app's
screens (H2, H3), whose responders' page opens this place in Maps.

H4, the part with no clock (2026-12-01, #214): **a case tells the
responders, and the reporter reads plainly that nobody has looked.**
The events Lambda follows a case and its messages (`src/events/
filters.json` admits `CASE#` since then) and, with `cases` and `push`
on, tells: a new case to every responder and admin but its reporter; each
move (`seen`, `going`, `closed`) to the reporter; a message to the other
side (the responders who have acted on the case, or all of them while
none has). Fixed words and the case's id, never anything written, a name
or a place; outside the five a day; once each. The responders are found
through a pointer the desk writes on the profile when the mark is set
(`GSI1` `CASESRESPONDERS`), the admins through the allowlist's index: no
scan. A case still `sent` carries `waiting: {since, overdue}` in every
view, `overdue` once two hours have passed (`WAIT_FOR_A_PERSON`),
worked out when it is read. Nothing is sent until a phone registers (N2)
and Apple's key is set (O7). The events Lambda gets the account's
`FLAGS` from `infra/main/events.tf` since #220 (the owner's lane), the
same value the member API and the desk get, so where `cases` is on it
tells of a case once that is deployed. Left for a question to the
owner: the second push after 30 minutes and the reporter's push at two
hours, which need something that runs on a clock.

**2026-12-01, later that day:** the owner answered #215 (no second push,
no reminder) and changed the shape (above, and CA1, CA3, CA7, CA11–CA13
in `DECISIONS.md`). What H1–H4 built stays where this file still uses
it; H6 and H7 retire the circle and the responders' marks and open
cases to every member.

H6, first piece (2026-12-02, #235): **every member, no circle,** in the
member API. With the `cases` flag on, every signed-in member may open a
case, list the open ones (and the closed, a page at a time) and read
any (`cases.may_use`); `casesMember` and `casesResponder` are retired,
the desk's People screen lost its two switches, its `PUT
/api/people/{id}/cases` ignores `member` and `responder`, and the
responders' pointer is no longer written or read. A member's view of
someone else's case is the whole case but for who reported it
(`reporter` null: "a member"), who made each change, and the place,
which stays the admins' until the next piece (it edits `CLAUDE.md`'s
rule, in the owner's lane); an admin's view is a responder's of before.
The first member other than the reporter to read a `sent` case's page
makes it `seen` by itself, in a conditional write. "I'm going" (`PUT`
and `DELETE /cases/{id}/going`, `goingBy`), never the reporter's
(`own_case`, so the names going never say who reported it), moves a `sent` or `seen` case
to `going` the first time and never back. "The cat is OK" (`PUT` and
`DELETE /cases/{id}/ok`, `okBy`), never the reporter's (`own_case`):
the second different person's closes the case as `ok`, its place
rounded, in the write that adds them, conditional on the status and on
how many had said it, so a race ends in one close and a 409 `closed`.
An admin closes alone with any outcome, `ok` included (`PUT
/cases/{id}/status`, admins only now; `seen` and `going` are no longer
set there). Every member writes on an open case; the reporter's
messages carry no name (`from: "reporter"`), anyone else's their name
(`from: "member"`). The reporter deletes their case (`DELETE
/cases/{id}`; anyone else, an admin included, 403 `not_yours`): one
write makes it a tombstone (`status` `deleted`, `GSI2` `CASES#deleted`,
off every list, 404 `gone` everywhere) and erases its place, `goingBy`
and `okBy`; its messages are deleted after it, and a second call
deletes any left. It is no false report and still one of the day's
three. `GET /me` says `cases.open` and keeps `member` (not stopped) and
`responder` (an admin) for the iPhone app until H7. The events Lambda
tells a new case to the admins (no responders; the volunteers come in
the next piece), each move to the reporter, the reporter's message to
whoever has acted on the case (moved it, going, OK, or written) or the
admins, anyone else's to the reporter, and nothing of a deleted case;
deleting an account takes the person out of `goingBy` and `okBy` too.
Next: the exact place to every member (the owner's lane), then the
volunteers' switch with one push each, and Report on a case.

H6, second piece (2026-12-02, #239): **volunteers are told of a new
case, once, and a case can be reported.** `PATCH /api/v1/me` takes
`caseAlerts`, the switch "Tell me about cats that need help": off until
the person turns it on, theirs to turn off, read as `cases.alerts` in
`GET /me`; with the `cases` flag off the key is ignored like any unknown
one and `alerts` is false. While it is on the profile also sits on
`GSI1` as `CASEALERTS` / `{userId}` (the index the retired responders'
pointer used), written and removed in the switch's own write, so the
events Lambda finds the volunteers with one query and no scan; nobody
had the switch before the pointer, so nobody is missing from it.
`DELETE /me` and a ban remove both in the write that marks the profile
(lifting a ban leaves it off); a stopped person may still be a
volunteer. A new case is pushed once to every volunteer and every
admin, never its reporter, outside the five a day, through B9's sender,
with fixed words and the case's id. A volunteer's push follows the
switch alone: `notifications` off neither silences it nor, on, grants
it; every other case notification still follows `notifications`. An
admin who is no volunteer is told as before. **`seen` by itself now
tells nobody** (it told the reporter "Your case was seen" from #214;
this file says the reporter is told of "I'm going" and the close), and
those two are told once each.
**Report on a case** (CA8): `POST /api/v1/reports` takes `targetType:
"case"` with the same reasons, note, answer and twenty a day; a case
that is not there, deleted or one's own answers the same and queues
nothing. Reports never hide or close a case. The desk's role does not
reach `CASE#` items (`infra/main/admin_api.tf`, the owner's lane), so a
report on a case carries a copy of what the desk shows (what is wrong,
the words, the photos, the status; never the place), written by the
member API, whose status the events Lambda keeps current; who opened the
case and their false reports come from their profile. The desk's
Reports screen draws it with "Leave it" (`dismiss`: the reports close,
the case stays) and "False report" (`remove`): the desk marks the
reports, and the events Lambda closes the case as `false_report` exactly
as an admin's close in the app does, in one transaction with the
reporter's count and, at the second, their stop; once however often it
is delivered, and not at all for a case already closed or deleted.
`hide` and `ban` are 400 for a case. Next: the exact place to every
member (the owner's lane); then H7, the iPhone app's screens (the switch
in Profile, Report on a case's page).

H6, the exact place (2026-12-02, #244; the owner's lane, CA3): **every
member sees the exact place of an open case.** `place` (`{lat, lon,
accuracyM}`, as the phone sent it) is in every member's view of an open
case, on its page, in the open list and in the reporter's own (`GET
/cases/mine` and the answer to opening it), not an admin's alone. A
closed case gives everyone who can read it the rounded place (three
decimals, no accuracy); a deleted case is `gone` and its place erased,
as built. Still in no log line, no push and no report's copy for the
desk. `GET /cases/info` says `placeShownTo: "everyone"`, so the form
can say so before sending. `CLAUDE.md`'s two sentences on the one
exception to rounding say so, in the same change. That ends H6's
backend. Next: H7, the iPhone app's screens (the switch in Profile,
Report on a case's page, the form's sentence on the place and its map
for every member).
