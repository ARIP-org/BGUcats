"""Cases (H4, the part with no clock, and H6): what a case tells whose
phone, and "nobody has looked yet" in what the reporter reads (09-cases.md,
"Telling the volunteers"). There are no responders since H6: a new case is
told to the admins and the volunteers (tests/app/test_cases_alerts.py);
here nobody has turned the volunteers' switch on. `seen` by itself tells
nobody: the reporter is told when someone is going, and when it closes.

Runs the member API, the desk's API and the events Lambda together, with
tests/events/stream.py where the table's stream would be and a list where
Apple would be (`events._deliver`). HELPER reports; THIRD and FOURTH are
members with no mark; ADMIN is an admin.
"""

import sys
from datetime import UTC, datetime, timedelta

import pytest

from app import handler
from common import cases
from events import handler as events
from tests.events.stream import Stream, _image

from .test_cases_open import CASE
from .test_cases_respond import close, desk, going, ok, open_case, read, say  # noqa: F401
from .test_friends import THIRD, people  # noqa: F401  (the fixture)
from .test_me import ADMIN, HELPER, aws, call  # noqa: F401  (the fixture)
from .test_posts import OTHER_SESSION, campus  # noqa: F401
from .test_push import register
from .test_reports import FOURTH, world  # noqa: F401  (the fixture)

EVERYONE = (ADMIN, HELPER, THIRD, FOURTH)
ADMIN_PHOTO = "01JD0000000000000000000PH9"
NEW = "A cat needs help: a new case"
GOING = "Someone is going to the cat"
CLOSED = "Your case was closed"
MESSAGE = "A new message on a case"


@pytest.fixture
def phones(desk, monkeypatch):  # noqa: F811
    """Push and cases on in the events Lambda, every person with a phone,
    and Apple a list."""
    monkeypatch.setattr(events, "PUSH", True)
    monkeypatch.setattr(events, "FLAGS", {"social": True, "cases": True})
    monkeypatch.setattr(events, "data_table", desk["data"])
    # The allowlist's items, on their index as the desk and Terraform write
    # them (docs/data-model.md, "ADMIN#"): how the admins are found.
    for who in EVERYONE:
        desk["data"].update_item(
            Key={"PK": f"ADMIN#{who}", "SK": "META"},
            UpdateExpression="SET GSI2PK = :entity, GSI2SK = :email",
            ExpressionAttributeValues={":entity": "ENTITY#ADMIN", ":email": who},
        )
    sent = []

    def deliver(device, payload, collapse):
        sent.append({"to": device["userId"], "key": collapse, **payload})
        return "sent"

    monkeypatch.setattr(events, "_deliver", deliver)
    for n, who in enumerate(EVERYONE):
        assert register(who, token=f"{n + 1:02x}" * 32)[0] == 200
    desk["stream"] = Stream(desk["social"])
    desk["sent"] = sent
    desk["id"] = {who: desk["me"][who]["userId"] for who in EVERYONE}
    return desk


def told(state):
    """(who, what it said), sorted: who is told at once is in no order."""
    names = {state["id"][who]: who for who in EVERYONE}
    found = [(names[p["to"]], p["aps"]["alert"]["body"]) for p in state["sent"]]
    state["sent"].clear()
    return sorted(found)


def settle(state):
    state["stream"].settle()
    return told(state)


# ---------------------------------------------------- Part 1: who is told

# The real sender, which loads push.py's packages, before a fixture puts a
# list in its place.
_real_deliver = events._deliver


def test_a_seeded_case_tells_exactly_these_people_these_words(phones):
    """Opened, seen, a message each way, going, closed."""
    open_case(text="Bleeding by the library, near the third bench")
    assert settle(phones) == [(ADMIN, NEW)]  # the admins, never the reporter

    # Before anyone has acted, the reporter's message goes to the admins.
    assert say("Still here", who=HELPER)[0] == 200
    assert settle(phones) == [(ADMIN, MESSAGE)]

    # The first other member to read it makes it seen, which tells nobody.
    assert read(who=FOURTH)[1]["case"]["status"] == "seen"
    assert settle(phones) == []

    # Now FOURTH has acted: the reporter's next message is FOURTH's alone.
    assert say("It went under the car", who=HELPER)[0] == 200
    assert settle(phones) == [(FOURTH, MESSAGE)]
    assert say("On my way, five minutes", who=FOURTH)[0] == 200
    assert settle(phones) == [(HELPER, MESSAGE)]

    assert going(FOURTH)[0] == 200
    assert settle(phones) == [(HELPER, GOING)]
    # A second "I'm going" is no move.
    assert going(THIRD)[0] == 200
    assert settle(phones) == []
    # THIRD said they are going: they hear the reporter too.
    assert say("Thank you both", who=HELPER)[0] == 200
    assert settle(phones) == [(FOURTH, MESSAGE), (THIRD, MESSAGE)]
    assert close("vet")[0] == 200
    assert settle(phones) == [(HELPER, CLOSED)]


def test_two_oks_tell_the_reporter_it_closed(phones):
    open_case()
    settle(phones)
    assert ok(THIRD)[0] == 200
    assert settle(phones) == []
    assert ok(FOURTH)[1]["case"]["outcome"] == "ok"
    assert settle(phones) == [(HELPER, CLOSED)]


def test_a_deleted_case_tells_nobody(phones):
    open_case()
    say("Words", who=FOURTH)
    settle(phones)
    assert call("DELETE", f"/api/v1/cases/{CASE}", email=HELPER)[0] == 200
    assert settle(phones) == []


def test_a_push_carries_the_case_and_nothing_anyone_wrote(phones):
    open_case(
        text="Secret words of the reporter",
        place={"lat": 31.262345, "lon": 34.801234, "accuracyM": 8},
    )
    phones["stream"].settle()
    say("Words of a message", who=HELPER)
    phones["stream"].settle()
    read(who=FOURTH)
    phones["stream"].settle()
    assert phones["sent"]
    for push in phones["sent"]:
        assert push["opens"] == {"kind": "case", "id": CASE}
        assert push["aps"]["alert"]["title"] == "BGU Cats"
        assert push["what"].startswith("case")
    everything = str(phones["sent"])
    for never in (
        "Secret",
        "Words of",
        "31.26",
        "34.80",
        "limping",
        "hurt",
        HELPER,
        phones["me"][HELPER]["displayName"],
        phones["me"][HELPER]["username"],
    ):
        assert never not in everything, never


def test_a_case_is_told_past_the_days_cap(phones):
    reporter, admin = phones["id"][HELPER], phones["id"][ADMIN]
    for who in (reporter, admin):
        for n in range(events.PUSH_DAILY_CAP):
            assert events.notify(who, "friendPosted", f"post:P{n}", name="Maya") is True
        assert events.notify(who, "friendPosted", "post:P-over", name="Maya") is False
    phones["sent"].clear()

    open_case()
    assert settle(phones) == [(ADMIN, NEW)]
    assert going(FOURTH)[0] == 200
    assert settle(phones) == [(HELPER, GOING)]
    # Not counted in the day either: the cap is still five.
    day = datetime.now(UTC).strftime("%Y-%m-%d")
    pushed = phones["social"].get_item(Key={"PK": f"USER#{reporter}", "SK": f"PUSHED#{day}"})
    assert pushed["Item"]["count"] == events.PUSH_DAILY_CAP


def test_notifications_off_means_none_of_a_cases_either(phones):
    for who in (ADMIN, HELPER):
        assert call("PATCH", "/api/v1/me", {"notifications": False}, email=who)[0] == 200
    open_case()
    assert settle(phones) == []
    going(FOURTH)
    assert settle(phones) == []


@pytest.mark.parametrize("off", ["push", "cases", "no flags"])
def test_with_the_cases_flag_or_push_off_nothing_is_told(phones, monkeypatch, off):
    if off == "push":
        monkeypatch.setattr(events, "PUSH", False)
    elif off == "cases":
        monkeypatch.setattr(events, "FLAGS", {"social": True})
    else:
        monkeypatch.setattr(events, "FLAGS", {})
    open_case()
    phones["stream"].settle()
    say("Hello", who=HELPER)
    phones["stream"].settle()
    read(who=FOURTH)
    say("Coming", who=FOURTH)
    phones["stream"].settle()
    assert phones["sent"] == []


def test_each_change_is_told_once_however_often_it_is_delivered(phones):
    open_case()
    item = phones["social"].get_item(Key=cases.case_key(CASE))["Item"]
    record = {
        "eventName": "INSERT",
        "dynamodb": {
            "Keys": {"PK": {"S": item["PK"]}, "SK": {"S": "META"}},
            "SequenceNumber": "1",
            "NewImage": _image(item),
        },
    }
    for _ in range(3):
        assert events.handler({"Records": [record]}, None) == {"batchItemFailures": []}
    assert told(phones) == [(ADMIN, NEW)]
    phones["stream"].settle()  # the stream's own delivery of the same change
    assert told(phones) == []


def test_a_profile_marked_a_responder_before_h6_is_told_no_more(phones):
    """The old pointer on GSI1 (`CASESRESPONDERS`) is no longer read."""
    phones["social"].update_item(
        Key={"PK": f"USER#{phones['id'][FOURTH]}", "SK": "PROFILE"},
        UpdateExpression="SET casesResponder = :t, GSI1PK = :r, GSI1SK = :id",
        ExpressionAttributeValues={
            ":t": True,
            ":r": "CASESRESPONDERS",
            ":id": phones["id"][FOURTH],
        },
    )
    open_case()
    assert settle(phones) == [(ADMIN, NEW)]


def test_the_admins_are_read_from_one_index_not_a_scan(phones, monkeypatch):
    """The admins come from the allowlist's index. Nothing scans."""

    def no_scan(*_, **__):
        raise AssertionError("the table was scanned")

    monkeypatch.setattr(events.social_table, "scan", no_scan, raising=False)
    monkeypatch.setattr(events.data_table, "scan", no_scan, raising=False)
    assert events._admins() == {phones["id"][ADMIN]}


def test_an_admin_who_opens_a_case_is_not_told_of_it(phones):
    # ADMIN's own encounter, with a photo of it.
    phones["data"].put_item(
        Item={
            "PK": f"PHOTO#{ADMIN_PHOTO}",
            "SK": "META",
            "photoId": ADMIN_PHOTO,
            "sessionId": OTHER_SESSION,
            "status": "unlabeled",
            "mediaType": "photo",
        }
    )
    open_case(who=ADMIN, sessionId=OTHER_SESSION, photoIds=[ADMIN_PHOTO])
    assert settle(phones) == []
    # A member who reads the case of an admin tells nobody; one who is
    # going tells the admin.
    assert read(who=FOURTH)[1]["case"]["status"] == "seen"
    assert settle(phones) == []
    assert going(FOURTH)[0] == 200
    assert settle(phones) == [(ADMIN, GOING)]


def test_a_case_cannot_be_told_when_the_sender_cannot_be_loaded(phones, monkeypatch):
    """push.py's packages missing: nothing is sent and nothing fails."""
    monkeypatch.setattr(events, "_deliver", _real_deliver)
    monkeypatch.setitem(sys.modules, "events.push", None)
    open_case()
    phones["stream"].settle()  # asserts the Lambda reported no failed record
    assert read(who=FOURTH)[0] == 200
    phones["stream"].settle()


# ------------------------------------------- Part 2: "nobody has looked yet"


T0 = datetime(2026, 12, 1, 8, 0, tzinfo=UTC)


def _at(moment):
    return moment.strftime("%Y-%m-%dT%H:%M:%S.%fZ")


@pytest.fixture
def clock(monkeypatch):
    now = {"t": T0}
    monkeypatch.setattr(handler.api, "now_iso", lambda: _at(now["t"]))
    return now


def _views(who=HELPER, responder=FOURTH):
    """The case as its reporter reads it, in their list, and in another
    member's list of open cases (the list is not a reading of the page)."""
    one = call("GET", f"/api/v1/cases/{CASE}", email=who)[1]["case"]
    (mine,) = call("GET", "/api/v1/cases/mine", email=who)[1]["cases"]
    (listed,) = call("GET", "/api/v1/cases", email=responder)[1]["cases"]
    return one, mine, listed


def test_waiting_turns_overdue_at_two_hours_and_goes_once_seen(desk, clock):  # noqa: F811
    opened = open_case()
    assert opened["waiting"] == {"since": _at(T0), "overdue": False}

    clock["t"] = T0 + timedelta(hours=1, minutes=59)
    for view in _views():
        assert view["waiting"] == {"since": _at(T0), "overdue": False}

    clock["t"] = T0 + timedelta(hours=2)
    for view in _views():
        assert view["waiting"] == {"since": _at(T0), "overdue": True}

    assert read(who=FOURTH)[1]["case"]["status"] == "seen"
    for view in _views():
        assert view["waiting"] is None


def test_waiting_writes_nothing_and_leaves_the_order_alone(desk, clock):  # noqa: F811
    late, urgent = "01JD0000000000000000000CS2", "01JD0000000000000000000CS3"
    open_case(caseId=late, urgency="wait")  # the oldest, overdue first
    clock["t"] = T0 + timedelta(hours=1)
    open_case(caseId=urgent, urgency="now")
    clock["t"] = T0 + timedelta(hours=2, minutes=30)
    before = {c: desk["social"].get_item(Key=cases.case_key(c))["Item"] for c in (late, urgent)}

    listed = call("GET", "/api/v1/cases", email=FOURTH)[1]["cases"]
    # Overdue or not, the order is urgency first, then age.
    assert [(c["caseId"], c["waiting"]["overdue"]) for c in listed] == [
        (urgent, False),
        (late, True),
    ]
    after = {c: desk["social"].get_item(Key=cases.case_key(c))["Item"] for c in (late, urgent)}
    assert after == before


def test_the_two_hours_are_one_named_constant():
    assert cases.WAIT_FOR_A_PERSON == timedelta(hours=2)
    case = {"status": "sent", "createdAt": _at(T0)}
    edge = T0 + cases.WAIT_FOR_A_PERSON
    assert cases.waiting(case, edge - timedelta(microseconds=1))["overdue"] is False
    assert cases.waiting(case, edge)["overdue"] is True
    assert cases.waiting(case, _at(edge))["overdue"] is True
    for status in ("seen", "going", "closed"):
        assert cases.waiting({**case, "status": status}, edge) is None
