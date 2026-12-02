"""Delete every post in staging's app table, and what is the posts' own.

Staging's posts are test data. The owner asked for all of them to go on
2026-12-02, after testing TestFlight build 134. **Staging only:** the
script stops unless the credentials are the staging account's (read from
infra/main/backend/staging.hcl, 586943192664) and the profile is a
`bgucats-staging-*` one; a production or management profile is refused by
name before anything is called.

    aws sso login --profile bgucats-staging-admin --use-device-code
    AWS_PROFILE=bgucats-staging-admin python scripts/wipe_staging_posts.py
    AWS_PROFILE=bgucats-staging-admin python scripts/wipe_staging_posts.py --yes

The first prints what would go and changes nothing; only `--yes` deletes.

What goes, by docs/data-model.md ("Posts", "Cats, as the app sees them",
"Proposals, reports, moderation"), all in `bgucats-social`:

- every post (`POST#{id}` / `META`) and every like on it (`LIKE#{userId}`).
  The author's list, the feed and the cat's list are the post's own index
  entries, so they go with it;
- the reports of posts (`REPORT#` items whose `targetType` is `post`) and
  their one-per-person rows (`REPORTED#post#{id}` / `BY#…`), any
  moderation run of a post's text (`MOD#POSTTEXT#{id}`), and the counters
  that limit posting (`RATE#{userId}#posts#…`), so whoever tests can post
  again today;
- on each cat's public counters (`CAT#{id}` / `PUBLIC`): `posts` and
  `likes` are set to 0 (they count published posts and the likes on them,
  and none is left) and `lastSeenAt` is removed (only publishing a post
  sets it). The rest of the item (names, votes, popularity, feedings) is
  left to what it counts;
- each encounter that names a post (`USER#{id}` / `ENC#{sessionId}`) loses
  its `postId`. That change reaches the events Lambda like any other, and
  it counts the person's `posts`, points and badges, and the cats'
  popularity, again from the encounters (`count_encounter`): the five
  points of a posted day go, the encounter itself still counts.

Nothing in the dataset (`bgucats-data`) changes: the photos, encounters and
labels stay, as they do when an author deletes a post. New-cat proposals
stay, each in the state an admin left it.

Afterwards, `AWS_PROFILE=bgucats-staging-ro python scripts/recount.py`
says whether every counter is what its items add up to (give the events
Lambda a minute first).
"""

import argparse
import os
import re
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
STAGING_HCL = REPO / "infra" / "main" / "backend" / "staging.hcl"
PROFILE_PREFIX = "bgucats-staging-"
# The profiles every hand-run command names (CLAUDE.md, "Workflow"). The
# prefix rule already refuses them; naming them says why.
REFUSED_PROFILES = ("bgucats-prod-ro", "bgucats-prod-admin", "mgmt-ro", "mgmt-admin")


def staging_account():
    """The staging account's id, from the one file that names it."""
    return re.search(r"bgucats-tfstate-(\d{12})", STAGING_HCL.read_text()).group(1)


def staging_session(environ=None, make_session=None):
    """A boto3 session that is certainly staging, or the script stops."""
    environ = os.environ if environ is None else environ
    profile = environ.get("AWS_PROFILE", "")
    if profile in REFUSED_PROFILES or profile.startswith(("bgucats-prod-", "mgmt-")):
        sys.exit(f"{profile} is not staging. Staging only: AWS_PROFILE=bgucats-staging-admin. Nothing done.")
    if not profile.startswith(PROFILE_PREFIX):
        sys.exit(f"Staging only. Run it with AWS_PROFILE=bgucats-staging-admin (AWS_PROFILE is {profile or 'not set'}). Nothing done.")
    if environ.get("AWS_ACCESS_KEY_ID"):
        sys.exit("AWS_ACCESS_KEY_ID is set, and keys win over a profile. Unset it. Nothing done.")
    if make_session is None:
        import boto3

        make_session = boto3.Session
    session = make_session(profile_name=profile, region_name="us-east-1")
    account = session.client("sts").get_caller_identity()["Account"]
    if account != staging_account():
        sys.exit(
            f"Profile {profile} is account {account}, but staging is {staging_account()} "
            "(infra/main/backend/staging.hcl). Nothing done."
        )
    return session


def read(table):
    """Every item of the table, a page at a time."""
    items, start = [], None
    while True:
        page = table.scan(**({"ExclusiveStartKey": start} if start else {}))
        items.extend(page["Items"])
        start = page.get("LastEvaluatedKey")
        if not start:
            return items


def _key(item):
    return {"PK": item["PK"], "SK": item["SK"]}


def plan(items):
    """What the wipe deletes and changes, from the whole table: a dict of
    lists, nothing written."""
    out = {
        "posts": [],  # POST# / META
        "likes": [],  # POST# / LIKE#…
        "reports": [],  # REPORT# / META on a post
        "reported": [],  # REPORTED#post#… / BY#…
        "moderation": [],  # MOD#POSTTEXT#…
        "rates": [],  # RATE#{userId}#posts#…
        "cats": [],  # CAT# / PUBLIC with something a post set
        "encounters": [],  # USER# / ENC#… that names a post
    }
    for item in items:
        pk, sk = item["PK"], item["SK"]
        if pk.startswith("POST#"):
            out["posts" if sk == "META" else "likes"].append(item)
        elif pk.startswith("REPORT#") and item.get("targetType") == "post":
            out["reports"].append(item)
        elif pk.startswith("REPORTED#post#"):
            out["reported"].append(item)
        elif pk.startswith("MOD#POSTTEXT#"):
            out["moderation"].append(item)
        elif pk.startswith("RATE#") and "#posts#" in pk:
            out["rates"].append(item)
        elif pk.startswith("CAT#") and sk == "PUBLIC":
            if any(item.get(k) for k in ("posts", "likes", "lastSeenAt")):
                out["cats"].append(item)
        elif pk.startswith("USER#") and sk.startswith("ENC#") and item.get("postId"):
            out["encounters"].append(item)
    return out


def describe(found):
    """What the plan holds, in lines for a person."""
    states = {}
    for post in found["posts"]:
        states[post.get("status", "?")] = states.get(post.get("status", "?"), 0) + 1
    by_state = ", ".join(f"{status} {n}" for status, n in sorted(states.items()))
    return [
        f"Posts: {len(found['posts'])}" + (f" ({by_state})" if by_state else "")
        + f", with {len(found['likes'])} likes.",
        f"Reports of posts: {len(found['reports'])}, with {len(found['reported'])} one-per-person rows.",
        f"Moderation runs of a post's text: {len(found['moderation'])}. Posting rate counters: {len(found['rates'])}.",
        f"Cats whose posts and likes go back to 0 (and lose lastSeenAt): {len(found['cats'])}.",
        f"Encounters that name a post, which lose postId: {len(found['encounters'])}.",
    ]


def wipe(table, found):
    """Carry the plan out. Answers how many encounters had changed since
    they were read and were left as they are."""
    client_errors = table.meta.client.exceptions
    with table.batch_writer(overwrite_by_pkeys=["PK", "SK"]) as batch:
        for kind in ("likes", "posts", "reported", "reports", "moderation", "rates"):
            for item in found[kind]:
                batch.delete_item(Key=_key(item))
    for cat in found["cats"]:
        table.update_item(
            Key=_key(cat),
            UpdateExpression="SET posts = :zero, likes = :zero REMOVE lastSeenAt",
            ConditionExpression="attribute_exists(PK)",
            ExpressionAttributeValues={":zero": 0},
        )
    skipped = 0
    for enc in found["encounters"]:
        # One change each, which the events Lambda counts again from.
        try:
            table.update_item(
                Key=_key(enc),
                UpdateExpression="REMOVE postId",
                ConditionExpression="postId = :post",
                ExpressionAttributeValues={":post": enc["postId"]},
            )
        except client_errors.ConditionalCheckFailedException:
            skipped += 1  # posted again meanwhile: that post is not in this wipe
    return skipped


def main(argv=None, environ=None, make_session=None, say=print):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--yes", action="store_true", help="delete; without it, only count")
    parser.add_argument("--table", default="bgucats-social")
    args = parser.parse_args(argv)
    session = staging_session(environ, make_session)
    table = session.resource("dynamodb").Table(args.table)
    say(f"Staging, account {staging_account()}, table {args.table}.")
    found = plan(read(table))
    for line in describe(found):
        say(line)
    if not args.yes:
        say("Nothing deleted. Run again with --yes to delete all of it.")
        return found
    skipped = wipe(table, found)
    say("Deleted." + (f" {skipped} encounter(s) had a new post meanwhile and were left." if skipped else ""))
    say(
        "The events Lambda now counts points, posts and popularity again from the "
        "encounters; in a minute, AWS_PROFILE=bgucats-staging-ro python scripts/recount.py checks it."
    )
    return found


if __name__ == "__main__":
    main()
