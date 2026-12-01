"""Who may open a case and who acts on one (docs/app-plan/09-cases.md,
"Who acts: responders" and "The small circle"; the owner's CA1 and CA11).

Two marks on a person's `USER#{userId}` / `PROFILE` item, set by an admin
from the desk: `casesMember` (may open a case: the small circle) and
`casesResponder` (sees and acts on cases). Absent means false. Neither is
a role (common.admission keeps two), and neither is ever sent to another
member.

Every route of the cases backend asks these two questions here, so they
are answered the same way everywhere: nothing while the account's `cases`
flag is off; an admin is both while it is on, mark or no mark ("An admin
sees cases too"); otherwise the person's own mark. A banned person, or one
whose account is being deleted, is neither.

Since H1's second piece, also what both APIs agree on about a case (its
fixed lists, its key) and the number to call (CA4), which the desk sets
and the member API shows. Since the third, how a case moves, how it ends,
and the stop for false reports (CA8), which the desk lifts.
"""

import re

from common.admission import ROLE_ADMIN
from common.api import ApiError

MEMBER = "casesMember"
RESPONDER = "casesResponder"
# CA8: set on the reporter's profile, in the transaction that closes their
# second case as a false report. They may still read their cases; they open
# none until an admin lifts it from the desk. Not a mark the desk sets.
STOPPED = "casesStopped"
# How many of the person's cases were closed as false reports, ever: the
# count the stop is decided on (FALSE_REPORTS_STOP and over stops them).
FALSE_REPORTS = "casesFalseReports"
FALSE_REPORTS_STOP = 2


def enabled(flags):
    """Whether the account offers cases at all (its `cases` flag)."""
    return bool((flags or {}).get("cases"))


def _usable(profile):
    return (profile or {}).get("status", "active") == "active"


def _allowed(profile, role, flags, mark):
    if not enabled(flags) or not _usable(profile):
        return False
    if role == ROLE_ADMIN:
        return True
    return bool((profile or {}).get(mark))


def may_open(profile, role, flags):
    """May this person open a case (the small circle, CA11)?"""
    return _allowed(profile, role, flags, MEMBER)


def may_act(profile, role, flags):
    """May this person see and act on cases (a responder, CA1)?"""
    return _allowed(profile, role, flags, RESPONDER)


def stopped(profile):
    """Whether the person's cases are stopped for false reports (CA8)."""
    return bool((profile or {}).get(STOPPED))


def marks(profile):
    """The two marks as stored, and the stop, for the desk: absent is
    false."""
    return {
        MEMBER: bool((profile or {}).get(MEMBER)),
        RESPONDER: bool((profile or {}).get(RESPONDER)),
        STOPPED: stopped(profile),
    }


# --------------------------------------------------------------------------
# A case (H1, second piece): what both APIs agree on (09-cases.md, "What a
# case holds"; docs/data-model.md, "Cases").
# --------------------------------------------------------------------------

# What is wrong, from the form's fixed list; the words a person reads are
# the app's strings.
KINDS = ("hurt", "limping", "eyes", "thin", "still", "kitten", "other")
# How urgent, in the reporter's eyes (the order of the responders' list).
URGENCIES = ("now", "today", "wait")
# Whether the reporter can stay with the cat, come back, or neither.
STAYS = ("stay", "back", "no")
# Where a case is, in the only order it moves (H1, third piece): forward,
# one step or several, and any open status straight to `closed`.
STATUSES = ("sent", "seen", "going", "closed")
OPEN_STATUSES = STATUSES[:-1]
CLOSED = "closed"
# How it ended (09-cases.md, "What a case holds"); only a closed case has one.
OUTCOMES = ("vet", "treated", "not_found", "cared_for", "not_needed", "false_report")
FALSE_REPORT = "false_report"
# Messages on a case (CA5): as long as a case's own words, and 30 a day per
# person per case.
MESSAGE_MAX = 280
MESSAGES_PER_DAY = 30
TEXT_MAX = 280
PHOTOS_MIN, PHOTOS_MAX = 1, 6
# CA8: three cases a day per person (common.limits).
PER_DAY = 3

# The number to call when it is an emergency (CA4): one item, set from the
# desk. It may be a person's phone, so it is never logged and never in code.
NUMBER_MAX = 40
LABEL_MAX = 60
_NUMBER = re.compile(r"^[0-9 +\-()]+$")


def case_key(case_id):
    return {"PK": f"CASE#{case_id}", "SK": "META"}


def message_key(case_id, message_id):
    return {"PK": f"CASE#{case_id}", "SK": f"MSG#{message_id}"}


def moves_forward(current, wanted):
    """May a case at `current` move to `wanted`? Only forward; nothing
    moves a closed case."""
    if current == CLOSED or wanted not in STATUSES or current not in STATUSES:
        return False
    return STATUSES.index(wanted) > STATUSES.index(current)


def open_order(item):
    """The responders' list of open cases: `now` first, then `today`, then
    `wait`, the oldest first within each."""
    urgency = item.get("urgency")
    rank = URGENCIES.index(urgency) if urgency in URGENCIES else len(URGENCIES)
    return (rank, item.get("createdAt") or "", item.get("caseId") or "")


def settings_key():
    return {"PK": "SETTINGS#cases", "SK": "META"}


def clean_number(value):
    """The number as stored: digits, spaces, `+`, `-`, `(`, `)`, at most
    NUMBER_MAX characters and at least one digit; "" clears it. The error
    never repeats what was sent."""
    if value is None:
        return ""
    if not isinstance(value, str):
        raise ApiError(400, "number must be text")
    number = re.sub(r"\s+", " ", value).strip()
    if not number:
        return ""
    if len(number) > NUMBER_MAX:
        raise ApiError(400, f"number is longer than {NUMBER_MAX} characters")
    if not _NUMBER.match(number) or not any(c.isdigit() for c in number):
        raise ApiError(400, "number is digits, spaces, +, -, ( and )")
    return number


def call_info(settings):
    """What a reporter is shown: the number and who answers, or None while
    no number is set."""
    number = (settings or {}).get("number")
    if not number:
        return None
    return {"number": number, "label": (settings or {}).get("label") or ""}
