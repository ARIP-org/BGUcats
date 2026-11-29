# Lost animals

Written 2026-11-29 from what the owner said that day. **It is a
proposal, further off than cases (`09-cases.md`). Nothing in it is
built, and no milestone below starts until the owner has answered
LA1–LA9 in `DECISIONS.md`.**

## What the owner asked for

- A person who has **lost their pet files a report.**
- Reports are **public in the app,** and go to **the authorities.**
- **Whenever someone meets an animal and the app recognises it, it is
  checked against the lost reports,** so people learn by themselves
  that they met a lost animal.
- Perhaps **any animal,** not only cats.
- It changes what the app is for and what it is worth. "The real
  problem here is to make it work and not to fire it like that, because
  people should see the result."

## The one thing to understand

**The machinery exists; the evidence does not.** A lost pet's photos
are an enrolled template, a sighting is a query, and matching is the
cosine against templates that the app already runs for campus cats
(`CLAUDE.md`, "The one thing to understand"). Nothing new has to be
invented to try it.

What nobody has measured is whether it works **for this.** The owner's
photos are taken at home: close, in good light, of a pet that sits
still. A sighting is a street photo from two metres, at dusk, of an
animal that is leaving. That gap between the two kinds of photo is where
recognition models fail most, and the app's model has never been
measured across it.

What has been measured, on the campus cats (`research/FINDINGS.md`,
round 3): the right cat first in 3 to 5 of 13 sessions, in the top three
in 9 to 10. And the scores of a right guess (about 0.50–0.61), a wrong
one (about 0.43) and a cat never seen (about 0.41) **overlap.** A lost
cat that is not the one in front of the camera scores like a cat never
seen, so an automatic "this is a lost cat" would be wrong most of the
times it spoke. A false "we found your cat" to someone who has lost one
is cruel; a missed match is only today's world.

## So: it ranks, and the person who lost the pet decides

The app's rule for recognition holds here too: **it ranks; it never
decides** (`CLAUDE.md`, 1c). Recommended (LA3):

- **Possible sightings go to the person who lost the pet,** not alarms
  to the people who saw an animal. They know their animal best, they
  are the most willing to look, and a wrong candidate costs them a
  glance. Each one shows the sighting's photo, when, and the area, never
  who took it.
- **Their answer is the measurement:** "it's mine" or "not mine" on
  each candidate, kept like a contributor's pick in Capture, is what
  will one day earn a threshold.
- **The person who saw the animal is told only when the owner says
  "it's mine",** and is asked whether they will help.

**The place and the time do most of the work.** A sighting is compared
only with the reports filed near it and since the pet was lost. That
gallery is a handful of animals, not five hundred, and "in the top
three of a dozen" is a far easier question than the one the campus
numbers answer. It is the reason this might work before the model gets
any better. It is also unmeasured.

## Two directions

1. **A new sighting against the open reports.** After an encounter,
   the phone already has the photos' vectors for its guess. It compares
   them with the lost pets' templates nearby (downloaded like the shared
   vectors: a few kilobytes each) and sends the best few to the API as
   possible sightings.
2. **A new report against past sightings.** The pet may have been seen
   yesterday. That needs every encounter's vectors kept, and today only
   labeled photos' are (`CLAUDE.md`, "Shared vectors"). Keeping a query's
   vectors (about 4 KB a photo) is new (LA6).

**The model runs on the phone, as it does now.** No model code under
`src/` (`CLAUDE.md`, 1c). The iPhone app does not run the model yet:
that is the Swift app's own gap, and both directions wait for it.

## What the public sees

Recommended (LA4): the pet's photos and name, its kind and coat, the
**area** (a neighbourhood, never an address), the day it was lost, and
"contact through the app". **Never** the owner's phone, email or
address.

**Lost-pet scams are a known pattern:** someone claims to have found
the animal and asks for money first. The report's page says never to
pay before seeing the pet, and contact goes through the app (LA5).
Messages between people do not exist in the app yet; they would be new.

## Moderation

A report is public content, so everything in `06-moderation.md` applies
to its text and photos. Recommended (LA7): in the beta **an admin
approves each report before it is public;** a report closes itself
after 60 days unless renewed; the person who filed it closes it with
"found" or "no longer looking".

## Which animals

The model was pretrained on many species, but every number this project
has is for cats. Recommended (LA2): **cats only,** until cats have
numbers. Dogs would be a decision of their own: in many places a dog is
microchipped by law and any vet can read it, so the app adds least
where an answer already exists. A cat is less often chipped, roams, and
is the animal the app already knows how to photograph.

**A lost pet never joins the campus cats.** Its photos are templates in
a gallery of their own, never labels in the dataset, and they are
deleted when the report closes.

## How big it is

**On one campus, it will rarely fire.** A lost pet walking past someone
with the app open is rare among a few hundred people. The feature's
value grows with how many people point a phone at animals, which is a
city, not a campus. That is a different app: open sign-up, moderation
enforcing, support, and the owner's time. Recommended (LA8): campus
first, to prove the loop at all; the city only with the evidence.

## The authorities

Recommended (LA9): the same rule as cases (CA6). No body receives
reports until someone there has agreed to, in a form they chose. A
shelter or a city's lost-and-found list may be a better first partner
than an authority.

## Milestones (proposed; none starts before LA1–LA9)

| ID | What | Needs |
|---|---|---|
| T0 | **Measure it first** (research, no AWS, public data): enroll from one set of photos, query from another taken elsewhere, against a gallery the size of an area's open reports. Top-1 and top-3, knowns and unknowns apart (`CLAUDE.md`, "Evaluation") | LA1 |
| T1 | **Reports:** filing, the pet's photos as templates, approval, the public list behind a `lost` flag, closing | T0's numbers; LA2–LA5, LA7 |
| T2 | **Direction 1:** new sightings against open reports; the owner's list of possible sightings; "it's mine" / "not mine" | T1; the model in the iPhone app |
| T3 | **Direction 2:** encounters' vectors kept; a new report looks back over the past days nearby | T2; LA6 |
| T4 | **Contact** through the app, between the owner and the person who saw the pet | T2; LA5 |
| T5 | Shelters, the city, the authorities | LA9; T2's numbers |
