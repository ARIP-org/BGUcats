# Decisions that are the owner's

Everything in the plan that is not Claude's to choose. Each has what it
is, the options, a recommendation, and what waits on it.

**How to answer:** write the choice in the "Answer" column below and
commit, or say it in a session and have the session write it here. A
session treats an empty answer as unanswered. Where "Default" says
*may proceed*, work can start on the recommendation and be changed later
at the stated cost; where it says *blocks*, nothing listed starts without
an answer.

## Answer sheet

| ID | Question, short | Recommendation | Default | Answer |
|---|---|---|---|---|
| **A1** | Relational database? | No. DynamoDB | blocks F1 | Recommendation (2026-11-12) |
| **A2** | One table or a second one for the social data? | A second, `bgucats-social` | blocks F1 | Recommendation (2026-11-12) |
| **A3** | How do side effects run: table stream, or async invoke? | Stream | blocks F1 | Recommendation (2026-11-12) |
| A4 | How is the client rendered? | No build step, a small vendored renderer | may proceed | Recommendation (2026-11-12) |
| A5 | Push: straight to Apple, or through SNS? | Straight to Apple | may proceed until B9 | Recommendation (2026-11-12) |
| A6 | A custom domain now? | Buy it now, wire it when N4 needs it | may proceed until N4 | **Changed:** buy it now, **through AWS** (Route 53), with Claude running it in the owner's session. In the management account, where nothing needs unblocking (2026-11-12; `docs/MANUAL_STEPS.md`, step 16) |
| **D1** | Who may sign up? Sign in with Apple? | BGU Google accounts + invited others; Apple for external TestFlight | blocks F4 | Recommendation (2026-11-12) |
| **D2** | TestFlight: internal only, or external (a public link)? | Internal first, external at L2 | may proceed | Recommendation (2026-11-12) |
| **D3** | Whose posts are in the feed? | The whole campus, friends marked | blocks B3 | Recommendation (2026-11-12) |
| **D4** | Friends: instant, or by request? | Invite link instant; everything else by request | blocks B5 | Recommendation (2026-11-12) |
| **D5** | Phone number and contact matching | Not in the first build; invite links only | blocks B5b only | Recommendation (2026-11-12) |
| **D6** | Who names a cat: the poll, or an admin? | The poll leads; an admin can lock or remove | blocks B4 | Recommendation (2026-11-12) |
| D7 | Is a proposed new cat public before an admin approves? | The post is; the cat joins the gallery on approval | blocks B6 | **Changed:** nothing about a new cat is public until an admin approves it, the post included. The form keeps "& create a post"; the post is held (confirmed 2026-11-12) |
| D8 | When does "met" count? | At once, taken back if the label disagrees | blocks B7 | Recommendation (2026-11-12) |
| **D9** | GPA: what is graded, and where? | Design it first | blocks B7b | **Changed:** no grading by people. GPA is a popularity grade the app computes (2026-11-12) |
| **D10** | The feeding log | Design it first; check campus policy | blocks B7c | **Changed:** build it. Feeding spots on the map; each cat shows when it was last fed (2026-11-12) |
| D11 | Badges, points, levels: the rules | The table in `01-product.md` | may proceed | Recommendation (2026-11-12), adjusted for D9 and D10 |
| D12 | Extra frames behind each photo? | Yes, three, not shown | may proceed (off) | Recommendation: on (2026-11-12) |
| D13 | What "Add location" off means | Not shown on the post; still recorded for the dataset; reword | blocks E3 copy | Recommendation (2026-11-12) |
| **D14** | Deleting an account: what happens to its cat photos? | Kept, cut loose from the person | blocks B10 | Recommendation (2026-11-12) |
| **D15** | Reporting a post; reasons; who answers within a day | Add it to the design | blocks B8 | Recommendation (2026-11-12) |
| D16 | Age and terms | 16+, a short terms page | blocks L2 | 16+ (2026-11-12) |
| D17 | Languages at the first external build | English and Hebrew; Russian and Arabic after | may proceed | Recommendation (2026-11-12) |
| D18 | What sends a notification | A friend's post, a friend request, your name idea leading | blocks B9 | Recommendation (2026-11-12) |
| **M1** | Sending people's photos and text to Google | Yes, paid tier only, said in the privacy policy | blocks C1 | Recommendation (2026-11-12) |
| M2 | When moderation starts acting | After a gold set and two weeks of shadow | may proceed (shadow) | Recommendation (2026-11-12) |
| M3 | If Google is down | Hold for an admin; never publish unchecked | may proceed | Recommendation (2026-11-12) |
| M4 | A person's face in a cat photo | Hide from the feed, ask an admin | may proceed | Recommendation (2026-11-12) |
| **K1** | Re-rank: sending the query photo to Google live | Yes, same terms as M1 | blocks R3 | Recommendation (2026-11-12) |
| K2 | The bar the experiment must clear | In `07-rerank.md` | may proceed | Recommendation (2026-11-12) |
| K3 | Daily ceiling on Decision 1 spend | $2 a day per account | may proceed | Recommendation (2026-11-12) |
| P1 | Budgets for a public app | Keep $10 / $20 / $40 until L2; revisit there | may proceed | Recommendation (2026-11-12) |
| **P2** | When does the app reach production? | Dark behind flags from the start; on at L3 | blocks F1 | Recommendation, and **the first production promote is postponed**: staging works, production is fixed later (2026-11-12) |
| **P3** | Changing `CLAUDE.md`'s hard constraints | Agree in principle now; each pull request changes its own rule | blocks F4 | Recommendation (2026-11-12) |
| **R1** | Roles: how many, and what a collaborator is | — | blocks F4 | **The owner, 2026-11-12:** two roles. A collaborator is a user, with nothing extra. An admin is an admin. Admin screens are designed later; user-facing work comes first. Below |
| CA1 | Cases: who the responders are, and what they are | A mark on a user that opens the cases list; the owner names the first few | blocks H0 | **The owner, 2026-12-01:** no responders. Anyone who turns case alerts on is a volunteer and is told; everyone can look and act. Below |
| CA2 | Cases: how an encounter offers one | One quiet line on the result screen, not a question every time | blocks H1 | Recommendation (2026-11-30) |
| CA3 | Cases: an encounter behind every case; the exact place | Yes; the exact place on the case alone, seen by responders, rounded when it closes | blocks H1 | **The owner, 2026-12-01:** the exact place is seen by every member while the case is open ("everyone should have full info about it"); rounded when it closes. Below |
| CA4 | Cases: the promise, the number to call, when the reporter hears that nobody looked | Not an emergency service; the owner's number; two hours | blocks H0 | Recommendation (2026-11-30); **the owner, 2026-12-01 (#215):** one push per case, no reminder |
| CA5 | Cases: how a responder and a reporter talk | Short messages on the case; no phone numbers | blocks H1 | Recommendation (2026-11-30); with no responders since 2026-12-01, recommended: every member who sees the case writes on it (`09-cases.md`) |
| CA6 | Cases: outside bodies | None in the beta; a person forwards by hand; a body only once it has agreed | blocks H1 | Recommendation (2026-11-30); the person is an admin since 2026-12-01 |
| CA7 | Cases: who sees one | The reporter, responders, admins | blocks H1 | **The owner, 2026-12-01:** every signed-in member, in full, while it is open. Not everyone is notified. Below |
| CA8 | Cases: moderation | The circle only; three a day; two false reports stop a person; `graphic` never holds a case | blocks H1 | Recommendation (2026-11-30), **but any signed-in member opens a case (the owner, 2026-12-01)**; the rest stands. Below |
| CA9 | Cases: where real cases run | Drills on staging; real cases in production for the circle, after its first promote | blocks H5 | Recommendation (2026-11-30); for members, with no circle since 2026-12-01 |
| CA10 | Cases: the numbers before the circle grows | A person looks within an hour in nine of ten; every case ends with an outcome; twenty cases | blocks widening | Recommendation (2026-11-30); with no circle since 2026-12-01, they gate production and more people |
| CA11 | Cases: the small circle | A `cases` flag per account and a mark per person | blocks H1 | **The owner, 2026-12-01:** no circle. The `cases` flag per account alone; the marks per person go |
| CA12 | Cases: how one closes | Two people tap "The cat is OK", or an admin closes it; the reporter may delete their own | blocks H6 | **The owner, 2026-12-01** |
| CA13 | Cases: who is told | Whoever turns case alerts on: one push per new case | blocks H6 | **The owner, 2026-12-01** |
| LA1 | Lost animals: at all, and when | Measure first (T0); build after cases' beta has run | blocks T0 | |
| LA2 | Lost animals: which animals | Cats only, until cats have numbers | blocks T1 | |
| LA3 | Lost animals: who is told of a possible match | The person who lost the pet; the one who saw it only after "it's mine" | blocks T2 | |
| LA4 | Lost animals: what the public sees | Photos, name, coat, area, the day; never contact details | blocks T1 | |
| LA5 | Lost animals: contact | Through the app only; messages are new | blocks T4 | |
| LA6 | Lost animals: keeping every encounter's vectors | Yes, for looking back | blocks T3 | |
| LA7 | Lost animals: who files, and approval | Anyone signed in; an admin approves each in the beta; 60 days | blocks T1 | |
| LA8 | Lost animals: campus or city | Campus first; the city only with evidence | blocks T1 | |
| LA9 | Lost animals: the authorities | As CA6; a shelter may be the better first partner | blocks T5 | |

Bold is what blocks the first milestones.

**State, 2026-11-30: CA1–CA11 are answered, LA1–LA9 are not.** Twenty
questions came with two proposals the owner raised on 2026-11-29
(`09-cases.md`, `10-lost.md`). On 2026-11-30 the owner took every
recommendation for cases, so H1 may start; what is still theirs there
is a step, not a decision (O21). Lost animals wait for LA1–LA9, and
nothing else in the plan waits on either.

**State, 2026-11-12: all 35 are answered (R1, roles, was added by the owner).** Four answers differ from the
recommendation and are written out in their sections below: **A6, D7,
D9, D10**. With P2 the owner also postponed the first production promote.
Nothing in the plan now waits on a decision. What still needs the owner
is in `OWNER_STEPS.md`.

Two things the owner said that day that are not a row here:

- **The gaps in the design are closed while each feature is built,** not
  beforehand by a designer. The session building a feature proposes what
  the design left out, in the prototype's own components, shows it as
  screenshots, and the owner accepts or changes it in that pull request
  (`README.md`, rule 4; `01-product.md`, "What the design leaves out").
- **The feeding spots come later and block nothing.** Made-up spots
  until then (O12).

---

## Architecture

### A1. A relational database

**You asked.** You expect the app to need one.

**Answer: it does not, and I recommend against it.** The reasoning, with
every screen's query written out, is in `02-architecture.md`, "The
database question". Short version: a social graph is relational in
*shape*, but nothing the prototype shows needs a join the database must
do. Friends, likes, votes, leaderboards and the feed are each one key
lookup, one short list, or one batch read. A relational database on AWS
costs a VPC (the thing spec §8.1 forbids), or an always-on minimum above
the $40 budget stop, or a 15-second wake-up for the first person after a
quiet spell.

**If you still want one,** the only option that fits this project is
**Aurora DSQL** (serverless, PostgreSQL-compatible, no VPC, sign-in by
IAM, scales to zero with no wake-up). It is a new service on the
organization's allowlist, a new resource type, a new driver in the
Lambdas, schema migrations as a new step in the deploy, and a second
source of truth beside the dataset table. Not RDS, not Aurora Serverless
v2. Check DSQL's current limits before choosing: as of my knowledge it
enforced no foreign keys and allowed no extensions.

**What would change my answer:** search over text, reports that need ad
hoc queries every week, a friends-only feed for tens of thousands of
accounts, or several campuses with shared analytics.

### A2. One table or two

- *One:* add the social items to `bgucats-data`. Fewer moving parts.
- *Two (recommended):* a new `bgucats-social`, same shape (PK, SK, three
  indexes, on-demand, point-in-time recovery, deletion protection). The
  member API's role can then write only that table. A bug in "like" can
  never touch a photo record. ROADMAP principle 5: the dataset is the one
  irreplaceable asset.

Cost of changing later: a data migration. Decide now.

### A3. How side effects run

After a post or a name is written, four things must happen without the
person waiting: moderation, counters and badges, the feed's activity
cards, push.

- *DynamoDB stream → an events Lambda (recommended).* The table is the
  log; every change is delivered at least once; failures retry and then
  email through the existing alerts topic. Needs one new resource type
  (`aws_lambda_event_source_mapping`), a stream on the new table, and the
  Lambda boundary widened to read it. No new AWS service.
- *The API calls a second Lambda asynchronously.* No new resource type.
  An event is lost if the API dies between its write and the call, so
  every consumer needs its own "find what was missed" path.

### A4. How the client is rendered

`web/` has no build step and `CLAUDE.md` says it keeps none. The
prototype is about twenty screens with gestures and shared-element
transitions; the desk's `el()` helper does not scale to that.

- *No build step, plus a small renderer kept in the repo (recommended):*
  Preact with `htm`, about 15 KB, self-hosted under `web/vendor/` with a
  checksum, the way ONNX Runtime is. No toolchain, no CDN.
- *Plain DOM code as today.* No new dependency; more code, more bugs in
  state handling.
- *A build step (Vite, React or Svelte).* The usual choice in industry.
  Changes a `CLAUDE.md` rule, the CI, `native_bundle.py` and the tests.

May proceed on the recommendation; the first client milestone (E0) is
where it becomes expensive to change.

### A5. Push notifications

- *Straight to Apple from the events Lambda (recommended):* one secret
  (the `.p8` key) set with `set-secret.sh`, no new AWS resource type.
- *SNS mobile push:* AWS keeps the device list, but the platform
  application holds the key, and Terraform would put it in the state,
  which `CLAUDE.md` forbids. It would have to be made by script.

### A6. A custom domain

The prototype's invite link is `bgucats.app/i/…`. A domain is also what
Apple's universal links, the privacy policy address and printed posters
need. The organization's allowlist keeps domain registration off on
purpose, so the domain is bought at an outside registrar, and `acm` goes
onto the allowlist for the certificate (an `infra/org` change).

- *Buy now, wire at N4 (recommended).* Until then invite links use the
  CloudFront address.
- *Later.* Invite links are ugly for the beta; universal links wait.

**Answered 2026-11-12: buy it now, through AWS, and have Claude do it
once the owner has signed in.** The owner expected this to mean opening
the organization's allowlist for the one thing needed.

It needs nothing opened, because of where it is bought: **the management
account**, to which no service control policy applies. That is also the
right place for two other reasons. A member account's budget counts the
purchase, a domain costs about what the $20 line is, and crossing it
freezes every change in that account for the rest of the month; and a
domain should outlive accounts. So `route53domains` stays denied in
production and staging, exactly as `infra/org/scp.tf` says it must.

Built the same day: `infra/scripts/domain.sh` (check, buy with a price
ceiling and a typed "yes", status) and the step-by-step,
`docs/MANUAL_STEPS.md`, step 16. It runs in a codespace: a cloud session
has no AWS sign-in.

If the owner prefers the domain to sit in the production account after
all, say so: it can be moved between the organization's accounts later,
or bought there directly at the cost of two `infra/org` applies and a
raised budget for that month.

---

## Product

### D1. Who may sign up

Today: Google only, and only emails on the allowlist. The prototype's
sign-out text says "sign back in with your BGU email".

- *BGU Google accounts (`@post.bgu.ac.il`, `@bgu.ac.il`), plus anyone an
  admin or an invite link lets in (recommended).* Real one-per-person
  identity, which is also spec §9.1's answer to honest votes.
- *Any Google account.* Easiest; votes and the leaderboard are then only
  as honest as free accounts allow.
- *Invite only.*

**Sign in with Apple:** Apple's review (guideline 4.8) expects an
equivalent option beside Google, and external TestFlight goes through
review. Apple can hide the person's email, which defeats a domain check.
Recommended: add it when going external (L2), and let a hidden-email
Apple account in only through an invite link.

**A login for Apple's reviewer** is needed either way (O16).

Staging stays on its allowlist whatever is chosen here.

### D2. Internal or external TestFlight

- *Internal:* up to 100 people who are members of your App Store Connect
  team. No review. Right for the first builds.
- *External:* up to 10,000 by a public link. Each first build of a
  version passes Beta App Review, which applies the App Store's rules:
  report and block for user content (1.2), account deletion (5.1.1), a
  privacy policy, Sign in with Apple (4.8), a reviewer's login.

Recommended: internal until the launch gates (L1, L2) are met.

### D3. Whose posts are in the feed

The prototype's feed shows friends, says "friends see roughly where", and
ranks friends against each other. It does not say whether a stranger's
post appears.

- *The whole campus, friends marked, location to friends only
  (recommended).* A new person with no friends still sees a living feed;
  fifty cats do not make enough posts to split.
- *Friends and yourself only.* An empty app until you have friends.
- *Both, with a switch.* Needs a control the design does not have.

### D4. How people become friends

The prototype adds a friend with one tap and says anyone who joins with
your link "becomes your friend automatically".

- *Invite link: instant. Everything else (contacts, search): a request
  the other person accepts (recommended).* Sharing your link is consent.
  Being in someone's phone book is not, and a friend sees where you post.
- *Always instant, as drawn.*
- *Always by request.*

By-request needs two screens the design lacks: incoming requests, and a
pending state on the button.

### D5. Phone number and contact matching

The prototype: add your number "so friends who have it can find you";
"Find from contacts"; "numbers are only matched, never stored". It has no
step that proves a number is yours.

Without proof, anyone can type someone else's number and appear in that
person's friends' contact lists. With proof, each sign-up costs an SMS,
and the organization's rules cap SMS at $1 a month until you raise it.

- *Leave both out of the first build; invite links only (recommended).*
- *Ship it with an SMS code* (O17: SNS text messaging to Israel, a
  spending limit, possibly a sender name to register).
- *Ship it unproven for the internal beta only,* marked as such.

### D6. Who names a cat

Spec §9.2: any suggestion goes to an admin first, "the review step is not
optional". The prototype: suggest, it is in the poll, the leader is the
cat's name ("Named by vote · 128 of 235").

- *The poll leads. A suggestion enters the poll once moderation passes
  it; an admin can remove an option or lock a cat's name (recommended).*
  While moderation is in shadow (M2), every suggestion waits for an
  admin, which is spec §9.2 exactly.
- *Admin approves every suggestion, always.*
- *Admin names; the poll is advice.*

### D7. A new cat proposed from the camera

`CLAUDE.md`: cats are admin-curated. The prototype: "Add cat & create a
post", "New cat added — thanks!".

Planned either way: the person's "new cat" is a **proposal**; an admin
approves it as a new cat or merges it into an existing one, in the desk.
The open-set rule already says a false "new cat" costs one merge.

- *The post is public at once, tagged NEW; the cat is in the gallery and
  on the map only after approval (recommended).*
- *The cat is public at once.* Duplicates of existing cats will appear.
- *Nothing is public until approval.*

**Answered 2026-11-12: nothing is public until an admin approves.** The
owner's words: "a new cat has to go through admin without post."

What that means in the build:

- "New cat" sends a proposal to the desk. The cat is not in the gallery,
  on the map or in any feed.
- If the person also wrote a post, it is **held**, visible only to them
  as "waiting for an admin to confirm the new cat". When the admin
  approves the proposal as a new cat, or merges it into an existing one,
  the post goes on through the normal checks and is published under that
  cat. If the admin rejects the proposal, the post is not published.
- The toast "New cat added — thanks!" is no longer true at that moment.
  It needs new words ("Sent to the admins"); the designer's.

**Confirmed by the owner, 2026-11-12:** the form keeps "Add cat & create
a post", and the post is held as described.

### D8. When "met" counts

"Found 23 cats", the podium and several badges count cats a person met.
A person's claim is unchecked; an admin's label comes hours later.

- *Count at once; take it back if the label says another cat or the
  session is rejected (recommended).* The reward is immediate, which is
  what brings re-encounters, and the board cannot be padded for long.
- *Count only after a label.* Honest and slow.
- *Count the claim, never correct.*

### D9. GPA

Every cat has a "GPA / 4", the gallery sorts by it, "Grade a cat" earns a
point, and there is no screen to give a grade. Needed from the design:
where the control is, the scale (1–4? halves?), whether a grade can be
changed, whether your own grade is shown. And one sentence on what is
being graded, because a low score on a living animal reads differently
from a low score on a photo.

**Answered 2026-11-12: nobody grades a cat. If GPA stays, it is a
popularity grade the app works out** from how many encounters a cat has
and the points people earned from them. The owner is not sure GPA is
needed at all, and left the formula to the plan.

The formula (`01-product.md`, "GPA"): a cat's popularity is its counted
encounters in the last three months plus the points those encounters
earned; the grade is 1.0 to 4.0 relative to the most popular cat, and
"—" for a cat nobody has met in that time. It costs one counter per cat
and no screen, and one flag (`gpa`) hides it everywhere if the owner
decides it is not needed.

What this leaves without a meaning in the prototype, for the designer:
the row "Grade a cat +1" under "How you earn points", the counter "Cats
graded", and the badge "Critic". The plan proposes replacements
(`01-product.md`) and builds none of them until they are confirmed.

### D10. The feeding log

"Feed a cat — log food or water you left out, +10", the largest reward in
the app, with no screen. Before designing it: does the university or the
people who care for the cats want feeding encouraged? Ten points for an
unchecked tap will also be farmed. Options: design it; drop it from the
first build (recommended until the policy question is answered); make it
a check-in at a known feeding spot.

**Answered 2026-11-12: build it.** The campus has no policy against
feeding. It has set feeding spots, which go on the map so people know
where to feed. Every cat shows when it was last fed, as logged by people
using the app.

What that means in the build (`01-product.md`, "Feeding"):

- the feeding spots are a list the owner supplies with the regions (O12)
  and are drawn on the map;
- a person logs "I fed this cat", optionally at a spot; the cat's page
  shows "Last fed 3 hours ago";
- points for at most two feedings a day per person, so the largest reward
  cannot be farmed by tapping.

Still needed from the designer: where the "I fed this cat" control is (a
cat's page, the "You met" page, a feeding spot on the map), and how a
feeding spot looks on the map. The backend does not wait for that; the
screens do.

One thing to keep in mind: "last fed" is advice people act on. A false
log makes the next person walk past a hungry cat. So a feeding shows who
logged it to admins, can be reported, and the page says "logged by
people using the app", not "fed".

### D11. Badges, points, levels

The prototype names eight badges, three ways to earn points and "Level 4
· Campus Scout". It does not say what earns a badge or where levels start.
`01-product.md` proposes rules. May proceed on them; they are one data
file.

### D12. Extra frames behind each photo

The prototype's capture is one to four photos. The spec asks for bursts,
and round 1 of the research says variety across encounters matters most,
with several frames per query a free gain.

- *On each press, keep three frames a third of a second apart; show one;
  the others are stored with the encounter for recognition only
  (recommended, off until you say so).*
- *Exactly what is drawn.*

It must be said in the privacy text if on.

**Answered 2026-11-12: on.** The privacy text (O10) says so.

### D13. What "Add location" off means

The toggle's off state reads "the spot stays with you". Today every
encounter records the phone's location, rounded to about 100 m, for the
dataset and the admins.

- *Keep recording for the dataset; the toggle only decides whether the
  post shows the area to friends; change the words to "not shown on the
  post" (recommended).*
- *Off means nothing is recorded.* The dataset loses territory data from
  everyone who leaves it off.

**Answered 2026-11-12: the recommendation.** The owner also raised
making the location anonymous, and set it aside ("never mind"). For when
it comes back, what exists today: the location is rounded to about 100 m
before it is stored, it sits on the encounter and not on the person, and
no other member is ever sent coordinates, only an area's name, and only
to friends. What is not anonymous: an admin can see which account an
encounter came from. The stronger option, if wanted later, is to keep
only the area's id for encounters made in the app; it would cost the
dataset its territory detail.

### D14. Deleting an account

The dialog: "Your posts, badges, points and friends will be removed for
good." The cat photos that person took are the dataset.

- *Posts, votes, likes, friends and the profile are deleted. The photos
  and their sessions stay, with nothing left that points to the person;
  the dialog and the privacy policy say so (recommended).*
- *Photos are deleted too.* Every departure removes training data and
  templates.
- *The person chooses in the dialog.*

### D15. Reporting

The prototype has Report on a friend, with no reasons, and nothing on a
post. Apple's rule 1.2 for user content needs: report content, block a
person, and someone who acts within 24 hours.

Needed from the design: "Report" in a post's menu, a short list of
reasons, and what the reporter sees after. Needed from you: who reads
reports daily, and at how many reports from different people a post hides
itself until an admin looks (recommended: 3).

### D16. Age and terms

App Store Connect asks for an age rating, and user content needs terms
the person accepts. Recommended: 16 and over, a short terms page with a
zero-tolerance line for abuse, accepted once at first sign-in (O10).

### D17. Languages

The profile offers English, Hebrew, Russian, Arabic. Two of them read
right to left. Recommended: build every screen direction-neutral from the
first line of CSS; ship English and Hebrew at the first external build;
Russian and Arabic when a native speaker has read them (O14).

### D18. What sends a notification

The setting says "New cats nearby, friends' posts". "Nearby" would need
the phone's location while the app is closed, which is a heavy permission
for a small gain. Recommended triggers: a friend posted; someone asked to
be your friend or joined by your link; a name you suggested took the lead;
a cat you proposed was approved. No more than a few a day per person.

---

## Moderation

### M1. Sending people's content to Google

Moderation sends post text, names and photos to Google's API. Free-tier
requests are used to improve Google's products; paid-tier requests are
not (pricing page, read 2026-11-12). The project rounds GPS so a
contributor cannot be located; this is a bigger disclosure than that.

Recommended: yes; paid tier only, in every account including staging;
only content that is about to be public is sent (not the whole dataset);
the privacy policy names Google as a processor.

### M2. When moderation starts acting

`06-moderation.md` runs it in **shadow** first: verdicts are recorded and
an admin decides everything. It moves to **enforce** when a gold set of
names in four languages (O11) and two weeks of real traffic show the
thresholds work. You flip the flag. May proceed in shadow.

### M3. If Google does not answer

- *The item waits for an admin and is not public (recommended).*
- *The item is published and checked later.*

### M4. A person's face in a cat photo

- *Hidden from the feed until an admin looks; the photographer still sees
  their post (recommended).*
- *Published; flagged for an admin.*
- *Blurred automatically.* More code, and a wrong blur ruins a cat photo.

---

## Re-ranking

### K1. The query photo goes to Google while the person waits

Live re-ranking sends a small copy of the photo just taken, with photos
of the candidate cats, to Decision 1. Same disclosure as M1, but in real
time and for every scan. The research and shadow stages (R0–R2) only use
photos already uploaded.

### K2. The bar

`07-rerank.md` proposes: live only if, on at least 100 labeled encounters
of known cats, the right cat is first at least 10 points more often than
with the embedding alone, and in the top three no less often. Thirteen
sessions, which is what exists today, cannot show that.

### K3. A ceiling on spend

Google's bill is outside the AWS budgets. Recommended: a counter in the
table that stops Decision 1 calls at $2 a day per account (moderation
then falls to M3, re-ranking simply does not run), plus a budget alert in
Google Cloud (O5).

---

## Platform

### P1. AWS budgets

$10 emails, $20 freezes changes, $40 stops the API. A public app with
photos will stay far under that at campus size
(`02-architecture.md`, "What it costs"). Revisit at L2 with a month of
real numbers; a stopped API is then an outage for real users.

### P2. When production gets it

- *From the start, dark: every pull request merges, staging runs it,
  production can be promoted at any tag because the flags are off there;
  the app turns on in production at L3 (recommended).* Production keeps
  receiving fixes.
- *Hold all promotes until the app is done.* Production falls weeks
  behind `main`, and the first promote in the project's history would
  also be its largest.

The first promote has still never been made (`docs/ROADMAP.md`). Do it
before F1 (O3).

**Answered 2026-11-12: the recommendation, and the first promote is
postponed.** The owner: staging works; production is fixed later. So F1
does not wait for O3, and the app is built and tried on staging, where
the iPhone builds already point.

What that changes, so it is not a surprise later:

- Production stays where it is (no alarms, without the three fixes of
  early November) until the owner promotes.
- The guardrail changes (O4) are applied to staging only for now.
  Production's apply comes with its first promote, and must come before
  it: the deploy role there cannot create the new table or Lambdas until
  then.
- CI still plans production on every pull request. Those plans will
  show more and more to add. That is expected, not an error.
- The first promote ever will also be the largest. The rule that every
  feature ships behind a flag, off in production, is what keeps that
  safe, and is why it stays in force even though nothing is being
  promoted.

### R1. Roles (the owner, 2026-11-12)

Not a question the plan asked; the owner settled it unprompted:

> Collaborators are users. They don't have any other extensive
> permissions. An admin is an admin. We haven't designed an admin desk
> with statistics yet; we will do this later. For now we concentrate on
> the user's perspective.

What it means for the build:

- **Two roles, `user` and `admin`.** The plan's three levels (admin,
  collaborator, member) become two. Everyone who signs in and is
  admitted (D1) is a user; an admin is an admin on the allowlist.
- **Today's collaborators become users** with no loss: everything a
  collaborator can do today (Capture, the cat guesses, browsing the
  cats) is something every user can do. The stored value
  `role = collaborator` is read as `user`, so no allowlist item has to be
  rewritten; items written from F4 on say `user`.
- **Until sign-up opens, the allowlist is still the door.** With
  `signup_policy = allowlist` (staging, and production until L3), being
  on the allowlist is what admits a user, whatever the item's role.
- **Admin screens stay minimal and in the existing desk** until the
  admin desk is designed. The plan's desk additions (the moderation,
  reports and proposals queues, the people list) are needed for the app
  to work at all, because held posts and new cats wait for an admin
  (D7, M3). They are built as plain lists with approve and reject, in
  the desk's current style, and replaced when the admin desk has a
  design. No admin statistics are added beyond what Stats already has.
- **The order of work favours the user:** where a milestone has a user
  half and an admin half, the user half is built first and the admin
  half is the smallest thing that lets an admin act.

### P3. `CLAUDE.md`'s rules

This plan lifts "no browse, identify, voting or polls yet", amends "cats
are admin-curated" with proposals, and replaces "collaborator" with "user" (R1). Recommended:
you agree in principle now; each pull request that lifts a rule edits
that rule in the same change, so the file never promises something the
code does not do.

---

## Cases (`09-cases.md`)

The owner, 2026-11-29: a case for a cat that is hurt or sick, offered
after an encounter and possible on its own; a small circle for a long
while; moderation; and "people have to see the result". Each answer
below shapes what H1 builds.

**Answered 2026-11-30: every recommendation, CA1–CA11** ("take the
recommendations"). What stays the owner's is O21: the first responders,
who are marked in the app and never named in the repository, and the
number to call. Neither holds up the code; both come before the drill.

### CA1. The responders

Someone must look at every case. Two roles exist (R1).

- *A mark on a user, set by an admin, that opens the cases list and
  nothing else (recommended).* The owner names the first few: the
  people who already care for the campus cats.
- *Responders are admins.* They could then also label, merge and
  delete cats.

### CA2. How an encounter offers a case

- *One quiet line on the result screen: "Does this cat look hurt or
  sick?" (recommended).*
- *A question after every encounter.* Almost every cat is well; a
  question asked every time is soon dismissed unread.

### CA3. What a case keeps, and where

`CLAUDE.md` rounds every place to about 100 m. A responder needs the
spot.

- *Every case has an encounter behind it, written like any other, with
  its rounded place; the case alone holds the exact one, seen by
  responders and admins, and rounds it when it closes (recommended).*
  The rule in `CLAUDE.md` is edited by the pull request that builds it.
- *The exact place is kept after closing.* A record of where hurt cats
  were found, and of where people stood.
- *Rounded like everything else.* Responders search a football field.

### CA4. The promise

The form says what happens next, and what to do in an emergency.
Needed from you: **the number to call** (a vet, a rescue line, the
city), and **how long before a reporter hears that nobody has looked**
(recommended: two hours, with a reminder to every responder at 30
minutes). Recommended words: "This goes to a few volunteers who care
for the campus cats. It is not an emergency service."

### CA5. Talking about a case

- *Short messages on the case, between the reporter and the responders
  (recommended).* Nobody's number is shown.
- *The reporter may leave a phone number.*

### CA6. Outside bodies

- *None in the beta. A responder forwards a case by hand when it needs
  one. A body is added only once someone there has agreed to receive
  cases, in a form they chose (recommended).*
- *Automatic forwarding from the start.* To whom, and in what form, is
  not known yet; unasked-for reports teach the receiver to ignore them.

### CA7. Who sees a case

- *The reporter, the responders and the admins (recommended).*
- *Also the feed, or the cat's page.* Later, perhaps "under care".

### CA8. Moderation

Recommended: only people in the circle open cases, three a day each;
a responder can close one as a false report, and two of those stop the
person until an admin looks; `graphic` (`06-moderation.md`) never holds
a case; nothing leaves the circle before a person has read it and its
photos have passed the face check (M4).

### CA9. Where real cases run

Staging is deployed by every merge and promises nothing.

- *Drills on staging; real cases in production, for the circle, once
  production has had its first promote and the iPhone app has a build
  that talks to it (recommended).* Part of L3 comes earlier, for this
  feature only, with the allowlist still closed.
- *Real cases on staging.* Quicker; a real cat then depends on whatever
  was merged that hour.

### CA10. The numbers before the circle grows

Recommended: a person looks within an hour in nine cases of ten; every
case ends with an outcome within a week; at least twenty real cases.

### CA11. The small circle

- *A `cases` flag per account and a mark per person, set by an admin;
  the API answers 404 to anyone without both (recommended).*
- *A flag per account only.* Everyone on staging, or nobody.

### Cases, the owner's answers of 2026-12-01

The owner, in a session, for how cases start: "people on their own open
the case … all the people who had subscribed getting notifications
about the cases, they get the notification. They can look at this case
… they also have to be able to somehow mark that this case has been
resolved and the cat is all right. So it's like getting people notified
and gathering the volunteering force." And: "everyone, not just
volunteers. Everyone can see the case, not everyone gets notified, but
everyone should have full info about it." And: "reporter should be able
to delete the case also, 2 people is enough (or admin)."

- **CA1, CA11:** no responders and no circle. Any signed-in member opens
  a case and sees every open one; the `cases` flag of the account still
  turns the whole feature on or off (staging on, production off).
- **CA13:** a switch, "Tell me about cats that need help": whoever turns
  it on is a volunteer and gets **one push per new case**, never a
  second (#215).
- **CA3, CA7:** every member sees an open case in full, its exact place
  included; it is rounded when the case closes or is deleted.
- **CA12:** a case closes when **two people** (not its reporter) tap
  "The cat is OK", or when **an admin** closes it, with any outcome. The
  reporter may **delete** their own case at any time.

What these leave open is recommended in `09-cases.md`, as before.

---

## Lost animals (`10-lost.md`)

The owner, 2026-11-29: a person files a report of a lost pet; reports
are public and go to the authorities; every encounter is checked
against them; perhaps any animal; "make it work, not fire it like that".

### LA1. Whether, and when

- *Measure first (T0, research only, public data); build after cases'
  beta has run (recommended).*
- *Build now, beside cases.* Two unmeasured promises at once.

### LA2. Which animals

- *Cats only, until cats have numbers (recommended).*
- *Cats and dogs.* Every number this project has is for cats, and a
  dog is often microchipped already.

### LA3. Who is told of a possible match

The model's scores for a right cat, a wrong one and a cat never seen
overlap (`research/FINDINGS.md`, round 3).

- *The person who lost the pet sees possible sightings and answers
  "it's mine" or "not mine"; the person who saw the animal is told only
  after "it's mine" (recommended).*
- *The person who saw the animal is alerted at once.* Wrong most of
  the times it fires.

### LA4. What the public sees

Recommended: the photos, the name, the kind and coat, the area (never
an address), the day it was lost, and "contact through the app". Never
the owner's phone, email or address.

### LA5. Contact

- *Through the app only, with a warning about scams (recommended).*
  Messages between people are new to the app.
- *The owner may show a phone number.*

### LA6. Keeping every encounter's vectors

A new report can only look back at sightings whose vectors were kept.

- *Yes: about 4 KB a photo, deleted with the photo (recommended).*
- *No: reports only meet sightings made after them.*

### LA7. Who files a report, and approval

Recommended: anyone signed in; an admin approves each before it is
public during the beta; a report closes after 60 days unless renewed.

### LA8. Campus or city

On one campus a lost pet will rarely pass a phone. Recommended: campus
first, to prove the loop; the city only with evidence, since it means
open sign-up and moderation enforcing.

### LA9. The authorities

Recommended: as CA6. A shelter or a city's lost-and-found list may be a
better first partner than an authority.
