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
"""

from common.admission import ROLE_ADMIN

MEMBER = "casesMember"
RESPONDER = "casesResponder"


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


def marks(profile):
    """The two marks as stored, for the desk: absent is false."""
    return {
        MEMBER: bool((profile or {}).get(MEMBER)),
        RESPONDER: bool((profile or {}).get(RESPONDER)),
    }
