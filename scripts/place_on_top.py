"""Put everyone on the global top where their points stand (`GET /top`).

The global top (the owner's word of 2026-12-02) is read from GSI2 as
`TOP#ALL`, and the events Lambda keeps each person's `STATS#ALL` item there
after every change to their points (`place_on_top` in
src/events/handler.py). Points counted before that change have no place on
it until the person's next encounter, post or feeding. This writes the
place of every person whose stored points and account say they belong
somewhere other than where they are, with the Lambda's own rule and its
own conditional write, and nothing else: no counter, no other item.

**Staging only**, through the same checks as scripts/wipe_staging_posts.py:
a `bgucats-staging-*` profile on the staging account, or nothing is called.
Production has the app off (no one there has points); the day it opens,
running this there is the owner's to ask for by name.

    aws sso login --profile bgucats-staging-admin --use-device-code
    AWS_PROFILE=bgucats-staging-admin python scripts/place_on_top.py
    AWS_PROFILE=bgucats-staging-admin python scripts/place_on_top.py --yes

The first says how many would move and changes nothing; only `--yes`
writes. Running it twice writes nothing the second time. Afterwards
`AWS_PROFILE=bgucats-staging-ro python scripts/recount.py` finds no "top"
line.
"""

import argparse
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))

from recount import read
from wipe_staging_posts import staging_account, staging_session


def misplaced(items):
    """(the `STATS#ALL` item, where it belongs) for everyone who is not
    there, from the whole table: nothing written."""
    # Imported here: the module opens a boto3 resource when it loads, and
    # the caller has chosen the account by then.
    from events import handler as events

    profiles = {i["PK"]: i for i in items if i["PK"].startswith("USER#") and i["SK"] == "PROFILE"}
    out = []
    for item in items:
        if item["PK"].startswith("USER#") and item["SK"] == "STATS#ALL":
            want = events.top_entry(item, profiles.get(item["PK"]))
            if not events.top_is(item, want):
                out.append((item, want))
    return out


def main(argv=None, environ=None, make_session=None, say=print):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--yes", action="store_true", help="write; without it, only count")
    parser.add_argument("--table", default="bgucats-social")
    args = parser.parse_args(argv)
    session = staging_session(environ, make_session)
    table = session.resource("dynamodb").Table(args.table)
    say(f"Staging, account {staging_account()}, table {args.table}.")
    found = misplaced(read(table))
    on = sum(1 for _, want in found if want)
    say(f"{len(found)} to move: {on} onto the top or to a new place on it, {len(found) - on} off it.")
    if not args.yes:
        say("Nothing written. Run again with --yes to write it.")
        return found
    from events import handler as events

    written = sum(1 for stats, want in found if events.write_top(table, stats, want))
    left = len(found) - written
    say(f"Written: {written}." + (f" {left} changed meanwhile and were left to the events Lambda." if left else ""))
    return found


if __name__ == "__main__":
    main()
