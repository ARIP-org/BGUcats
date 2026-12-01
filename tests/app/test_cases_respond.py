"""Cases (H1, 3): the responders' side (09-cases.md, "Who acts:
responders", "Moderation"; the owner's CA1, CA5, CA7, CA8). A responder
lists and reads the cases, moves them on and closes them with how they
ended; two false reports stop a person until an admin lifts it; the
reporter and the responders talk on the case.

Runs the member API and the desk's API together, on made-up people and a
made-up number. HELPER and THIRD are in the circle; FOURTH is a responder.
"""

import json

import pytest
from ulid import ULID

import tests.admin.test_handler  # noqa: F401  (the env the desk's API reads, set at import)
from app import handler

from .test_cases import flag, mark
from .test_cases_open import CASE, body, settings_put, unsigned
from .test_friends import THIRD, people  # noqa: F401  (the fixture)
from .test_me import ADMIN, HELPER, aws, call  # noqa: F401  (the fixture)
from .test_posts import PHOTOS, SESSION, campus  # noqa: F401
from .test_reports import FOURTH, desk_call, world  # noqa: F401  (the fixture)

NUMBER = "+1 (555) 010-0199"


@pytest.fixture
def desk(world, monkeypatch):  # noqa: F811
    """The flag on, HELPER and THIRD in the circle, FOURTH a responder, a
    number set, and room for more than three cases a day in one test."""
    flag(monkeypatch, True)
    for who in (HELPER, THIRD):
        assert mark(world, who, member=True)[0] == 200
    assert mark(world, FOURTH, responder=True)[0] == 200
    call("POST", "/api/v1/me/terms", {"version": "2026-11"}, email=FOURTH)
    assert settings_put(NUMBER, "Made up")[0] == 200
    monkeypatch.setattr(handler, "CASES_PER_DAY", 20)
    return world


def open_case(who=HELPER, **over):
    status, answer = call("POST", "/api/v1/cases", body(**over), email=who)
    assert status == 200, answer
    return answer["case"]


def listed(who=FOURTH, **query):
    return call("GET", "/api/v1/cases", email=who, query=query or None)


def read(case_id=CASE, who=FOURTH):
    return call("GET", f"/api/v1/cases/{case_id}", email=who)


def move(status, outcome=None, case_id=CASE, who=FOURTH):
    sent = {"status": status}
    if outcome is not None:
        sent["outcome"] = outcome
    return call("PUT", f"/api/v1/cases/{case_id}/status", sent, email=who)


def say(words, who=HELPER, case_id=CASE, message_id=None):
    return call(
        "POST",
        f"/api/v1/cases/{case_id}/messages",
        {"messageId": message_id or str(ULID()), "text": words},
        email=who,
    )


def user_id(state, who):
    return state["me"][who]["userId"]


# ------------------------------------------------ Part 1: responders see cases


def test_a_responder_lists_and_reads_a_case(desk):
    reporters = open_case()
    status, answer = listed()
    assert status == 200, answer
    assert [c["caseId"] for c in answer["cases"]] == [CASE]

    status, answer = read()
    assert status == 200, answer
    case = answer["case"]
    # Everything the reporter sees, the same.
    for key in ("caseId", "status", "kinds", "text", "urgency", "canStay", "outcome"):
        assert case[key] == reporters[key], key
    assert [p["photoId"] for p in case["photos"]] == PHOTOS
    # And who reported it, who made each change, and their false reports.
    helper = desk["me"][HELPER]
    assert case["reporter"] == {
        "userId": helper["userId"],
        "displayName": helper["displayName"],
        "avatar": None,
    }
    assert case["history"] == [
        {
            "status": "sent",
            "at": reporters["history"][0]["at"],
            "by": {"userId": helper["userId"], "displayName": helper["displayName"]},
        }
    ]
    assert case["falseReports"] == 0
    # Never an address.
    assert HELPER not in json.dumps(case)

    # The reporter's own view is unchanged: never who.
    status, theirs = read(who=HELPER)
    assert status == 200
    assert "reporter" not in theirs["case"] and "falseReports" not in theirs["case"]
    assert set(theirs["case"]["history"][0]) == {"status", "at"}


def test_a_member_without_the_responder_mark_has_no_list(desk):
    open_case()
    for who in (HELPER, THIRD):
        status, answer = listed(who)
        assert (status, answer["code"]) == (404, "not_found"), who
        for state in ("open", "closed"):
            assert listed(who, state=state)[0] == 404
    # The reporter still reads their own; another member in the circle not.
    assert read(who=HELPER)[0] == 200
    status, answer = read(who=THIRD)
    assert (status, answer["code"]) == (404, "gone")


def test_the_open_list_is_most_urgent_first_then_oldest(desk):
    plan = [
        ("wait", "2026-12-01T08:00:00.000000Z"),
        ("now", "2026-12-01T10:00:00.000000Z"),
        ("today", "2026-12-01T07:00:00.000000Z"),
        ("now", "2026-12-01T09:00:00.000000Z"),
        ("today", "2026-12-01T11:00:00.000000Z"),
    ]
    ids = []
    for urgency, at in plan:
        case_id = str(ULID())
        open_case(caseId=case_id, urgency=urgency)
        # When each was opened, set apart so the order is the test's.
        desk["social"].update_item(
            Key={"PK": f"CASE#{case_id}", "SK": "META"},
            UpdateExpression="SET createdAt = :at, GSI2SK = :at",
            ExpressionAttributeValues={":at": at},
        )
        ids.append(case_id)
    # One already seen stays on the open list, in its place.
    assert move("seen", case_id=ids[3])[0] == 200
    order = [c["caseId"] for c in listed()[1]["cases"]]
    assert order == [ids[3], ids[1], ids[2], ids[4], ids[0]]
    # The same answer, the photos' addresses apart: each is signed with
    # the second it is made in.
    assert unsigned(listed(state="open")[1]["cases"]) == unsigned(listed()[1]["cases"])
    # Closed: off the open list, on the closed one.
    assert move("closed", "vet", case_id=ids[1])[0] == 200
    assert ids[1] not in [c["caseId"] for c in listed()[1]["cases"]]
    assert [c["caseId"] for c in listed(state="closed")[1]["cases"]] == [ids[1]]
    assert listed(state="everything")[0] == 400


def test_closed_cases_come_newest_first_a_page_at_a_time(desk, monkeypatch):
    monkeypatch.setattr(handler, "CASES_PAGE", 2)
    ids = [str(ULID()) for _ in range(5)]
    for case_id in ids:
        open_case(caseId=case_id)
        assert move("closed", "not_needed", case_id=case_id)[0] == 200
    seen, cursor = [], None
    while True:
        status, page = listed(state="closed", **({"cursor": cursor} if cursor else {}))
        assert status == 200, page
        assert len(page["cases"]) <= 2
        seen += [c["caseId"] for c in page["cases"]]
        cursor = page.get("cursor")
        if not cursor:
            break
    assert seen == ids[::-1]
    status, answer = listed(state="closed", cursor="bm90IGEgY3Vyc29y")
    assert (status, answer["code"]) == (400, "bad_cursor")


def test_an_admin_is_a_responder_with_the_flag_on(desk, monkeypatch):
    open_case()
    status, answer = listed(ADMIN)
    assert status == 200 and [c["caseId"] for c in answer["cases"]] == [CASE]
    assert read(who=ADMIN)[1]["case"]["reporter"]["userId"] == user_id(desk, HELPER)
    assert move("seen", who=ADMIN)[0] == 200


def test_with_the_flag_off_everything_is_404(desk, monkeypatch):
    open_case()
    flag(monkeypatch, False)
    for who in (ADMIN, FOURTH, HELPER):
        assert listed(who)[0] == 404
        assert listed(who, state="closed")[0] == 404
        assert read(who=who)[0] == 404
        assert move("seen", who=who)[0] == 404
        assert say("hello", who=who)[0] == 404
    flag(monkeypatch, True)
    assert read()[1]["case"]["status"] == "sent"
    assert read()[1]["case"]["messages"] == []


# ------------------------------------------ Part 2: status, outcome, false reports


def test_each_allowed_move_and_the_reporter_sees_it(desk):
    allowed = [
        ["seen", "going", "closed"],
        ["going", "closed"],
        ["seen", "closed"],
        ["closed"],
    ]
    for steps in allowed:
        case_id = str(ULID())
        open_case(caseId=case_id)
        for step in steps:
            outcome = "treated" if step == "closed" else None
            status, answer = move(step, outcome, case_id=case_id)
            assert status == 200, (steps, step, answer)
            assert answer["case"]["status"] == step
            # Each change adds who and when.
            last = answer["case"]["history"][-1]
            assert last["status"] == step
            assert last["by"]["userId"] == user_id(desk, FOURTH)
        reporters = read(case_id, who=HELPER)[1]["case"]
        assert [h["status"] for h in reporters["history"]] == ["sent", *steps]
        assert all(set(h) == {"status", "at"} for h in reporters["history"])
        assert (reporters["status"], reporters["outcome"]) == ("closed", "treated")


def test_what_a_move_refuses(desk):
    open_case()
    assert move("going")[0] == 200
    refused = {
        "backwards": (move("seen"), 409, "changed"),
        "back to sent": (move("sent"), 400, None),
        "closed with no outcome": (move("closed"), 400, None),
        "an unknown outcome": (move("closed", "eaten"), 400, None),
        "an outcome while open": (move("going", "vet"), 400, None),
        "an unknown status": (move("lost"), 400, None),
    }
    for what, ((status, answer), want, code) in refused.items():
        assert status == want, (what, answer)
        if code:
            assert answer["code"] == code, what
    # The 409 carries the case as it is now.
    status, answer = move("seen")
    assert answer["case"]["status"] == "going"
    # A closed case is not changed again, its outcome neither.
    assert move("closed", "vet")[0] == 200
    for status_, outcome in (("closed", "treated"), ("going", None), ("seen", None)):
        status, answer = move(status_, outcome)
        assert status == 409, (status_, answer)
        assert answer["case"]["outcome"] == "vet"
    assert move("closed", "treated")[1]["code"] == "closed"
    status, answer = move("seen", case_id=str(ULID()))
    assert (status, answer["code"]) == (404, "gone")
    # Only a responder moves a case: its reporter is not one.
    status, answer = move("closed", "not_needed", who=HELPER)
    assert (status, answer["code"]) == (404, "not_found")


def test_the_same_change_twice_is_once(desk):
    open_case()
    first = move("seen")
    assert first[0] == 200
    again = move("seen", who=ADMIN)
    assert again[0] == 200
    assert [h["status"] for h in again[1]["case"]["history"]] == ["sent", "seen"]
    assert move("closed", "cared_for")[0] == 200
    status, answer = move("closed", "cared_for")
    assert status == 200
    assert [h["status"] for h in answer["case"]["history"]] == ["sent", "seen", "closed"]


def test_two_responders_racing_one_gets_409(desk, monkeypatch):
    """Both read the case `sent`; the first to write wins, and the other is
    told it changed, with the case as it is now."""
    open_case()
    stale = desk["social"].get_item(Key={"PK": f"CASE#{CASE}", "SK": "META"})["Item"]
    assert move("going", who=ADMIN)[0] == 200
    real = handler._case_item
    reads = iter([stale])
    monkeypatch.setattr(
        handler, "_case_item", lambda case_id: next(reads, None) or real(case_id)
    )
    status, answer = move("closed", "not_found")
    assert (status, answer["code"]) == (409, "changed"), answer
    assert answer["case"]["status"] == "going"
    assert [h["status"] for h in answer["case"]["history"]] == ["sent", "going"]


def test_nothing_moves_a_case_by_itself(desk):
    """The app never says someone is going unless a responder said so: a
    case only ever moves through the route above."""
    open_case()
    for who in (HELPER, FOURTH, ADMIN):
        read(who=who)
        listed(who)
    say("Is anyone coming?")
    assert read()[1]["case"]["status"] == "sent"


def test_the_second_false_report_stops_the_person_and_an_admin_lifts_it(desk):
    helper = user_id(desk, HELPER)
    first, second, third = (str(ULID()) for _ in range(3))
    open_case(caseId=first)
    open_case(caseId=second)
    assert read(second)[1]["case"]["falseReports"] == 0
    assert move("closed", "false_report", case_id=first)[0] == 200
    assert read(second)[1]["case"]["falseReports"] == 1
    info = call("GET", "/api/v1/cases/info", email=HELPER)[1]
    assert (info["ready"], info["stopped"]) == (True, False)

    assert move("closed", "false_report", case_id=second)[0] == 200
    profile = desk["social"].get_item(Key={"PK": f"USER#{helper}", "SK": "PROFILE"})["Item"]
    assert profile["casesStopped"] is True and int(profile["casesFalseReports"]) == 2
    info = call("GET", "/api/v1/cases/info", email=HELPER)[1]
    assert (info["ready"], info["stopped"]) == (False, True)
    assert info["number"] == NUMBER  # still there: it is for an emergency
    status, answer = call("POST", "/api/v1/cases", body(caseId=third), email=HELPER)
    assert (status, answer["code"]) == (403, "stopped")
    # Their own cases they still read; the same request as before is still
    # answered with its case.
    assert read(first, who=HELPER)[0] == 200
    assert call("POST", "/api/v1/cases", body(caseId=first), email=HELPER)[0] == 200

    # The desk sees the mark, and a user cannot lift it.
    on_desk = {p["email"]: p for p in desk_call("GET", "/api/people")[1]["people"]}
    assert on_desk[HELPER]["casesStopped"] is True
    assert on_desk[THIRD]["casesStopped"] is False
    assert desk_call("PUT", f"/api/people/{helper}/cases", {"stopped": False}, email=HELPER)[0] == 403
    assert desk_call("PUT", f"/api/people/{helper}/cases", {"stopped": True})[0] == 400
    assert desk_call("PUT", f"/api/people/{helper}/cases", {"stopped": "no"})[0] == 400
    assert call("GET", "/api/v1/cases/info", email=HELPER)[1]["stopped"] is True

    status, answer = desk_call("PUT", f"/api/people/{helper}/cases", {"stopped": False})
    assert status == 200, answer
    assert answer["casesStopped"] is False and answer["casesMember"] is True
    info = call("GET", "/api/v1/cases/info", email=HELPER)[1]
    assert (info["ready"], info["stopped"]) == (True, False)
    open_case(caseId=third)
    # The count stays: the next false report stops them again.
    assert move("closed", "false_report", case_id=third)[0] == 200
    assert call("GET", "/api/v1/cases/info", email=HELPER)[1]["stopped"] is True


def test_the_stop_is_never_sent_to_the_person_or_other_members(desk):
    for case_id in (str(ULID()), str(ULID())):
        open_case(caseId=case_id)
        assert move("closed", "false_report", case_id=case_id)[0] == 200
    helper = user_id(desk, HELPER)
    for answer in (
        call("GET", "/api/v1/me", email=HELPER)[1],
        call("GET", f"/api/v1/users/{helper}", email=THIRD)[1],
    ):
        text = json.dumps(answer)
        assert "casesStopped" not in text and "casesFalseReports" not in text


# --------------------------------------------------- Part 3: messages on a case


def test_the_reporter_and_a_responder_exchange_messages(desk):
    open_case()
    ids = [str(ULID()) for _ in range(3)]
    status, answer = say("  It is under the bench.  ", message_id=ids[0])
    assert status == 200, answer
    mine = answer["message"]
    assert mine["text"] == "It is under the bench."
    assert (mine["from"], mine["mine"], mine["messageId"]) == ("reporter", True, ids[0])
    assert say("On my way, ten minutes.", who=FOURTH, message_id=ids[1])[0] == 200
    assert say("Thank you!\nI will wait.", message_id=ids[2])[0] == 200

    helper, fourth = desk["me"][HELPER], desk["me"][FOURTH]
    for who, me in ((HELPER, helper), (FOURTH, fourth)):
        messages = read(who=who)[1]["case"]["messages"]
        assert [m["messageId"] for m in messages] == ids, who
        assert [m["from"] for m in messages] == ["reporter", "responder", "reporter"]
        assert [m["mine"] for m in messages] == [
            me is helper,
            me is fourth,
            me is helper,
        ]
        assert messages[1]["name"] == fourth["displayName"]
        assert messages[0]["name"] == helper["displayName"]
        assert set(messages[0]) == {"messageId", "from", "name", "text", "at", "mine"}
        text = json.dumps(messages)
        assert HELPER not in text and FOURTH not in text  # no address, ever
    # On the reporter's list too.
    assert len(call("GET", "/api/v1/cases/mine", email=HELPER)[1]["cases"][0]["messages"]) == 3


def test_a_member_who_is_neither_cannot_write_or_read(desk):
    open_case()
    assert say("hello")[0] == 200
    status, answer = say("me too", who=THIRD)
    assert (status, answer["code"]) == (404, "gone")
    assert read(who=THIRD)[0] == 404
    # Without any mark at all.
    assert mark(desk, THIRD, member=False)[0] == 200
    status, answer = say("me too", who=THIRD)
    assert (status, answer["code"]) == (404, "not_found")
    assert len(read()[1]["case"]["messages"]) == 1


def test_a_closed_case_refuses_messages(desk):
    open_case()
    sent = str(ULID())
    assert say("first", message_id=sent)[0] == 200
    assert move("closed", "vet")[0] == 200
    for who in (HELPER, FOURTH):
        status, answer = say("after", who=who)
        assert (status, answer["code"]) == (409, "closed"), who
    # The one already sent, sent again, is still the one.
    assert say("first", message_id=sent)[0] == 200
    assert len(read()[1]["case"]["messages"]) == 1


def test_thirty_a_day_per_person_per_case(desk):
    open_case()
    other = str(ULID())
    open_case(caseId=other)
    for n in range(30):
        assert say(f"message {n}")[0] == 200, n
    status, answer = say("one more")
    assert (status, answer["code"]) == (429, "rate_limited")
    assert answer["retryAfter"] > 0
    # Another case, and another person, count by themselves.
    assert say("on the other case", case_id=other)[0] == 200
    assert say("a responder's", who=FOURTH)[0] == 200


def test_the_same_message_id_twice_is_once(desk):
    open_case()
    message_id = str(ULID())
    first = say("Under the bench.", message_id=message_id)
    assert first[0] == 200
    again = say("Under the bench.", message_id=message_id)
    assert again == first
    assert len(read()[1]["case"]["messages"]) == 1
    # Someone else's id is not theirs to answer with.
    status, _ = say("mine?", who=FOURTH, message_id=message_id)
    assert status == 409


def test_what_a_message_refuses(desk, monkeypatch):
    open_case()
    refused = {
        "no text": say(""),
        "281 characters": say("x" * 281),
        "not a ULID": call(
            "POST",
            f"/api/v1/cases/{CASE}/messages",
            {"messageId": "nope", "text": "hi"},
            email=HELPER,
        ),
    }
    for what, (status, answer) in refused.items():
        assert status == 400, (what, answer)
    assert say("x" * 280)[0] == 200
    # The terms come first.
    desk["social"].update_item(
        Key={"PK": f"USER#{user_id(desk, HELPER)}", "SK": "PROFILE"},
        UpdateExpression="REMOVE termsVersion",
    )
    status, answer = say("hi")
    assert (status, answer["code"]) == (403, "terms_required")
