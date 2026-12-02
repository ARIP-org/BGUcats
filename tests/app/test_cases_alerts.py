"""Cases (H6, 2, Part 1): the volunteers' switch and one push to each
(09-cases.md, "Who acts: everyone, and volunteers are told" and "Telling
the volunteers"; the owner's CA13 of 2026-12-01, #215).

"Tell me about cats that need help" (`caseAlerts` on `PATCH /me`, read as
`cases.alerts`) is the person's own, off until they turn it on. A new case
is told once to every volunteer and every admin, never to its reporter;
a volunteer by the switch alone, whatever `notifications` says.

Runs the member API, the desk's API and the events Lambda together, with
tests/events/stream.py where the table's stream would be and a list where
Apple would be. HELPER reports and is a volunteer; THIRD is a volunteer;
FOURTH has the switch off; ADMIN is an admin and no volunteer.
"""

import pytest
from boto3.dynamodb.conditions import Key

from app import handler
from common import cases
from events import handler as events
from tests.events.stream import _image

from .test_bans import ban
from .test_cases import flag
from .test_cases_open import CASE
from .test_cases_push import (  # noqa: F401  (the fixtures)
    GOING,
    MESSAGE,
    NEW,
    phones,
    settle,
)
from .test_cases_respond import close, desk, going, open_case, say  # noqa: F401
from .test_friends import THIRD, people  # noqa: F401  (the fixture)
from .test_me import ADMIN, HELPER, aws, call  # noqa: F401  (the fixture)
from .test_posts import campus  # noqa: F401
from .test_profile import bucket  # noqa: F401  (the fixture)
from .test_reports import FOURTH, desk_call, world  # noqa: F401  (the fixture)

CLOSED = "Your case was closed"


def switch(who, on):
    return call("PATCH", "/api/v1/me", {"caseAlerts": on}, email=who)


def alerts(who):
    return call("GET", "/api/v1/me", email=who)[1]["cases"]["alerts"]


def pointed(state):
    """Whose profile is on the volunteers' index, by email."""
    names = {state["me"][who]["userId"]: who for who in state["me"]}
    found = state["social"].query(
        IndexName="GSI1", KeyConditionExpression=Key("GSI1PK").eq(cases.ALERTS_INDEX)
    )["Items"]
    return sorted(names.get(i["userId"], i["userId"]) for i in found)


@pytest.fixture
def volunteers(phones):  # noqa: F811
    """HELPER and THIRD turned the switch on; FOURTH and ADMIN did not."""
    for who in (HELPER, THIRD):
        status, me = switch(who, True)
        assert status == 200, me
        assert me["cases"]["alerts"] is True
    settle(phones)
    return phones


# ------------------------------------------------------------ the switch


def test_the_switch_is_off_until_turned_on_and_is_the_persons_own(desk):  # noqa: F811
    for who in (HELPER, THIRD, FOURTH, ADMIN):
        assert alerts(who) is False
    assert pointed(desk) == []

    status, me = switch(THIRD, True)
    assert (status, me["cases"]["alerts"]) == (200, True)
    assert alerts(THIRD) is True and alerts(FOURTH) is False
    assert pointed(desk) == [THIRD]
    profile = desk["social"].get_item(
        Key={"PK": f"USER#{me['userId']}", "SK": "PROFILE"}
    )["Item"]
    assert (profile["caseAlerts"], profile["GSI1SK"]) == (True, me["userId"])

    # Off again at any time: the pointer goes in the same write.
    assert switch(THIRD, False)[1]["cases"]["alerts"] is False
    assert pointed(desk) == []
    assert "GSI1PK" not in desk["social"].get_item(
        Key={"PK": f"USER#{me['userId']}", "SK": "PROFILE"}
    )["Item"]

    # Not a yes or a no: refused, and nothing changes.
    for wrong in ("yes", 1, None):
        assert switch(THIRD, wrong)[0] == 400
    assert alerts(THIRD) is False


def test_with_the_cases_flag_off_the_key_is_unknown(desk, monkeypatch):  # noqa: F811
    assert switch(THIRD, True)[0] == 200
    flag(monkeypatch, False)
    # As any unknown key: alone it is nothing to change, beside another it
    # is ignored. The switch reads false while the flag is off.
    assert switch(FOURTH, True)[0] == 400
    status, me = call(
        "PATCH", "/api/v1/me", {"caseAlerts": True, "theme": "cats-dark"}, email=FOURTH
    )
    assert status == 200 and me["cases"]["alerts"] is False
    assert alerts(THIRD) is False
    flag(monkeypatch, True)
    assert alerts(FOURTH) is False and alerts(THIRD) is True
    assert pointed(desk) == [THIRD]


def test_a_stopped_person_may_still_be_a_volunteer(desk):  # noqa: F811
    desk["social"].update_item(
        Key={"PK": f"USER#{desk['me'][THIRD]['userId']}", "SK": "PROFILE"},
        UpdateExpression="SET casesStopped = :t",
        ExpressionAttributeValues={":t": True},
    )
    status, me = switch(THIRD, True)
    assert status == 200
    assert (me["cases"]["member"], me["cases"]["alerts"]) == (False, True)


# ------------------------------------------------- one push for each case


def test_a_new_case_tells_the_other_volunteer_and_the_admin_once(volunteers):
    """The seeded account: two volunteers (one the reporter), an admin, and
    a member with the switch off."""
    open_case()
    assert settle(volunteers) == [(ADMIN, NEW), (THIRD, NEW)]
    # Never a second one: the same case sent again by the outbox, and the
    # stream's own change delivered again, tell nobody.
    open_case()
    item = volunteers["social"].get_item(Key=cases.case_key(CASE))["Item"]
    record = {
        "eventName": "INSERT",
        "dynamodb": {
            "Keys": {"PK": {"S": item["PK"]}, "SK": {"S": "META"}},
            "SequenceNumber": "1",
            "NewImage": _image(item),
        },
    }
    assert events.handler({"Records": [record]}, None) == {"batchItemFailures": []}
    assert settle(volunteers) == []


def test_turning_the_switch_off_stops_them(volunteers):
    assert switch(THIRD, False)[0] == 200
    open_case()
    assert settle(volunteers) == [(ADMIN, NEW)]


def test_an_admin_who_is_a_volunteer_is_told_once(volunteers):
    assert switch(ADMIN, True)[0] == 200
    open_case()
    assert settle(volunteers) == [(ADMIN, NEW), (THIRD, NEW)]


def test_a_banned_volunteer_is_told_nothing_and_leaves_no_pointer(volunteers):
    assert ban(volunteers, THIRD)[0] == 200
    assert pointed(volunteers) == [HELPER]
    settle(volunteers)
    open_case()
    assert settle(volunteers) == [(ADMIN, NEW)]
    # Lifting the ban leaves the switch off: it is theirs to turn on again.
    user_id = volunteers["me"][THIRD]["userId"]
    assert desk_call("POST", f"/api/people/{user_id}/unban")[0] == 200
    assert alerts(THIRD) is False and pointed(volunteers) == [HELPER]


def test_a_deleted_volunteer_is_told_nothing_and_leaves_no_pointer(volunteers, bucket):  # noqa: F811
    assert call("DELETE", "/api/v1/me", {"confirm": "delete"}, email=THIRD)[0] == 200
    assert pointed(volunteers) == [HELPER]
    settle(volunteers)  # the deletion runs to its end
    open_case()
    assert settle(volunteers) == [(ADMIN, NEW)]
    user_id = volunteers["me"][THIRD]["userId"]
    left = [
        i
        for i in volunteers["social"].scan()["Items"]
        if user_id in str(i) and i.get("GSI1PK") == cases.ALERTS_INDEX
    ]
    assert left == []


def test_a_volunteer_lagging_on_the_index_is_read_again(volunteers, monkeypatch):
    """The index may still list someone who turned it off a moment ago:
    the profile decides."""
    third = volunteers["me"][THIRD]["userId"]
    assert switch(THIRD, False)[0] == 200
    monkeypatch.setattr(events, "_volunteers", lambda: {third})
    open_case()
    assert settle(volunteers) == [(ADMIN, NEW)]


def test_notifications_off_a_volunteer_hears_of_new_cases_and_nothing_else(volunteers):
    assert call("PATCH", "/api/v1/me", {"notifications": False}, email=THIRD)[0] == 200
    open_case()
    assert settle(volunteers) == [(ADMIN, NEW), (THIRD, NEW)]
    # THIRD acts on the case: the reporter's message would reach them, and
    # does not; the reporter hears of "I'm going" as before.
    assert going(THIRD)[0] == 200
    assert settle(volunteers) == [(HELPER, GOING)]
    assert say("Thank you", who=HELPER)[0] == 200
    assert settle(volunteers) == []
    # FOURTH, with the switch off and notifications on, hears the messages
    # of a case they act on, and no new case.
    assert say("Coming too", who=FOURTH)[0] == 200
    assert settle(volunteers) == [(HELPER, MESSAGE)]
    assert say("Thanks", who=HELPER)[0] == 200
    assert settle(volunteers) == [(FOURTH, MESSAGE)]


def test_notifications_on_does_not_grant_a_new_case(volunteers):
    """FOURTH has notifications on and the switch off: told of no case."""
    me = call("GET", "/api/v1/me", email=FOURTH)[1]
    assert me["notifications"] is True and me["cases"]["alerts"] is False
    open_case()
    assert FOURTH not in [who for who, _ in settle(volunteers)]


def test_the_reporter_hears_of_going_and_the_close_once_each(volunteers):
    """And `seen` by itself tells nobody."""
    open_case()
    settle(volunteers)
    assert call("GET", f"/api/v1/cases/{CASE}", email=FOURTH)[1]["case"]["status"] == "seen"
    assert settle(volunteers) == []
    assert going(THIRD)[0] == 200
    assert going(FOURTH)[0] == 200
    assert settle(volunteers) == [(HELPER, GOING)]
    assert close("vet")[0] == 200
    assert close("vet")[0] == 200  # the same close again: once
    assert settle(volunteers) == [(HELPER, CLOSED)]


@pytest.mark.parametrize("off", ["push", "cases"])
def test_with_cases_or_push_off_nothing_is_collected(volunteers, monkeypatch, off):
    if off == "push":
        monkeypatch.setattr(events, "PUSH", False)
    else:
        monkeypatch.setattr(events, "FLAGS", {"social": True})
    open_case()
    going(THIRD)
    say("Hello", who=HELPER)
    volunteers["stream"].settle()
    assert volunteers["sent"] == []


def test_the_volunteers_are_read_from_one_index_not_a_scan(volunteers, monkeypatch):
    def no_scan(*_, **__):
        raise AssertionError("the table was scanned")

    monkeypatch.setattr(events.social_table, "scan", no_scan, raising=False)
    monkeypatch.setattr(events.data_table, "scan", no_scan, raising=False)
    assert events._volunteers() == {volunteers["me"][w]["userId"] for w in (HELPER, THIRD)}


def test_the_lambdas_agree_on_the_switch_and_the_stop():
    assert events.CASE_ALERTS == cases.ALERTS == "caseAlerts"
    assert events.CASE_ALERTS_INDEX == cases.ALERTS_INDEX
    assert events.CASE_OPEN_STATUSES == cases.OPEN_STATUSES
    assert events.CASE_FALSE_REPORTS == cases.FALSE_REPORTS
    assert events.CASE_STOPPED == cases.STOPPED
    assert events.CASE_FALSE_REPORTS_STOP == cases.FALSE_REPORTS_STOP
    assert "caseSeen" not in events.PUSH_WORDS and "seen" not in events.CASE_MOVES
    assert handler.cases is cases
