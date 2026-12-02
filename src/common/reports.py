"""Reports: what both APIs agree on (docs/app-plan/06-moderation.md,
"Reports, blocks and bans"; docs/data-model.md, "Proposals, reports,
moderation"). Apple's rule 1.2 for content people make: report it, block
the person, and someone who acts within a day.
"""

# What can be reported, and what its id is: a post's id; a person's user id
# (their page, or their photo); a name in a cat's poll, "{catId}/{nameKey}";
# a case's id (since H6, CA8: only while the account's `cases` flag is on).
TARGETS = ("post", "user", "avatar", "name", "case")
CASE = "case"

# Why. A fixed list, so a report is something to count; the words a person
# reads are the app's strings (web/i18n/, "report.reason.*").
REASONS = ("spam", "offensive", "harassment", "privacy", "not_cat", "other")

# open: waits for an admin. actioned: an admin hid or removed the thing.
# dismissed: an admin looked and left it.
STATUSES = ("open", "actioned", "dismissed")

NOTE_MAX = 280
# This many different people reporting a post hide it until an admin looks.
# Never a case, however many report it (09-cases.md, "Moderation"): a call
# for help that three people can silence is worse than a false one.
HIDE_AT = 3

# What an admin may answer about a reported case: leave it, or close it as
# a false report, exactly as an admin's close does (the events Lambda does
# it: the desk's role does not reach a case). Never `hide`.
CASE_ACTIONS = ("dismiss", "remove")


def case_snapshot(case):
    """What a report on a case carries of it, for the desk, whose role
    does not reach `CASE#` items: what the reporter of the report saw,
    fixed when it was made, and the case's status and outcome, which the
    events Lambda keeps current (`refresh_case_reports`). Never the place
    and never who reported the case: the report's `targetOwnerId` is that."""
    return {
        "status": case.get("status"),
        "outcome": case.get("outcome"),
        "kinds": list(case.get("kinds") or []),
        "text": case.get("text") or "",
        "urgency": case.get("urgency"),
        "photoIds": list(case.get("photoIds") or []),
        "createdAt": case.get("createdAt"),
    }


def report_key(report_id):
    return {"PK": f"REPORT#{report_id}", "SK": "META"}


def reported_pk(target_type, target_id):
    """The partition that holds one item per person who reported a thing:
    counting it is "how many different people"."""
    return f"REPORTED#{target_type}#{target_id}"
