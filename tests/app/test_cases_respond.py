"""Cases (H1, 3, as H6 reshaped it): every member acts on a case
(09-cases.md, "Who acts: everyone", "How a case ends", "Moderation"; the
owner's CA1, CA5, CA7, CA8, CA12 of 2026-12-01). Any member lists and
reads the cases, says "I'm going" and "The cat is OK"; two people's "OK"
close a case; an admin closes one alone with any outcome; two false
reports stop a person until an admin lifts it; every member talks on it.

Runs the member API and the desk's API together, on made-up people and a
made-up number. HELPER reports; THIRD and FOURTH are plain members with no
mark (there are none); ADMIN is an admin.
"""

import json
from decimal import Decimal

import pytest
from ulid import ULID

import tests.admin.test_handler  # noqa: F401  (the env the desk's API reads, set at import)
from app import handler

from .test_cases import flag
from .test_cases_open import CASE, body, settings_put, unsigned
from .test_friends import THIRD, people  # noqa: F401  (the fixture)
from .test_me import ADMIN, HELPER, aws, call  # noqa: F401  (the fixture)
from .test_posts import PHOTOS, SESSION, campus  # noqa: F401
from .test_reports import FOURTH, desk_call, world  # noqa: F401  (the fixture)

NUMBER = "+1 (555) 010-0199"


@pytest.fixture
def desk(world, monkeypatch):  # noqa: F811
    """The flag on, a number set, the terms accepted by everyone who acts,
    and room for more than three cases a day in one test."""
    flag(monkeypatch, True)
    for who in (THIRD, FOURTH, ADMIN):
        call("POST", "/api/v1/me/terms", {"version": "2026-11"}, email=who)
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


def move(status, outcome=None, case_id=CASE, who=ADMIN):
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


def close(outcome, case_id=CASE, who=ADMIN):
    return move("closed", outcome, case_id=case_id, who=who)


def going(who=THIRD, case_id=CASE, method="PUT"):
    return call(method, f"/api/v1/cases/{case_id}/going", email=who)


def ok(who=THIRD, case_id=CASE, method="PUT"):
    return call(method, f"/api/v1/cases/{case_id}/ok", email=who)


def stale_once(monkeypatch, item):
    """The next member's action reads `item`, as if it had read the case a
    moment before someone else wrote; every read after is the table's."""
    real = handler._open_case_for
    reads = iter([item])

    def first_stale(user, role, case_id):
        found = next(reads, None)
        return (found, False) if found is not None else real(user, role, case_id)

    monkeypatch.setattr(handler, "_open_case_for", first_stale)


def stored(state, case_id=CASE):
    return state["social"].get_item(Key={"PK": f"CASE#{case_id}", "SK": "META"})["Item"]


# -------------------------------------------- Part 1: every member reads cases


def test_any_member_lists_and_reads_a_case_and_an_admin_reads_all(desk):
    reporters = open_case()
    for who in (THIRD, FOURTH, ADMIN):
        status, answer = listed(who)
        assert status == 200, answer
        assert [c["caseId"] for c in answer["cases"]] == [CASE]

    status, answer = read(who=FOURTH)
    assert status == 200, answer
    case = answer["case"]
    for key in ("caseId", "kinds", "text", "urgency", "canStay", "outcome"):
        assert case[key] == reporters[key], key
    assert [p["photoId"] for p in case["photos"]] == PHOTOS
    # Not who reported it, nor who changed it; where, when it has one
    # (this one was sent with none; tests/app/test_cases_place.py).
    assert case["reporter"] is None
    assert all(set(h) == {"status", "at"} for h in case["history"])
    assert case["place"] is None and "falseReports" not in case
    assert HELPER not in json.dumps(case)

    # An admin: who reported it, who made each change, their false reports.
    helper, fourth = desk["me"][HELPER], desk["me"][FOURTH]
    case = read(who=ADMIN)[1]["case"]
    assert case["reporter"] == {
        "userId": helper["userId"],
        "displayName": helper["displayName"],
        "avatar": None,
    }
    assert [h["by"]["userId"] for h in case["history"]] == [helper["userId"], fourth["userId"]]
    assert case["falseReports"] == 0

    # The reporter's own view: never who.
    theirs = read(who=HELPER)[1]["case"]
    assert theirs["reporter"] is None and theirs["mine"] is True
    assert "falseReports" not in theirs
    assert all(set(h) == {"status", "at"} for h in theirs["history"])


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
    assert read(ids[3])[1]["case"]["status"] == "seen"
    order = [c["caseId"] for c in listed()[1]["cases"]]
    assert order == [ids[3], ids[1], ids[2], ids[4], ids[0]]
    # The same answer, the photos' addresses apart: each is signed with
    # the second it is made in.
    assert unsigned(listed(state="open")[1]["cases"]) == unsigned(listed()[1]["cases"])
    # Closed: off the open list, on the closed one.
    assert close("vet", case_id=ids[1])[0] == 200
    assert ids[1] not in [c["caseId"] for c in listed()[1]["cases"]]
    assert [c["caseId"] for c in listed(state="closed")[1]["cases"]] == [ids[1]]
    assert listed(state="everything")[0] == 400


def test_closed_cases_come_newest_first_a_page_at_a_time(desk, monkeypatch):
    monkeypatch.setattr(handler, "CASES_PAGE", 2)
    ids = [str(ULID()) for _ in range(5)]
    for case_id in ids:
        open_case(caseId=case_id)
        assert close("not_needed", case_id=case_id)[0] == 200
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


def test_with_the_flag_off_everything_is_404(desk, monkeypatch):
    open_case()
    flag(monkeypatch, False)
    for who in (ADMIN, FOURTH, HELPER):
        assert listed(who)[0] == 404
        assert listed(who, state="closed")[0] == 404
        assert read(who=who)[0] == 404
        assert close("vet", who=who)[0] == 404
        assert say("hello", who=who)[0] == 404
        for method in ("PUT", "DELETE"):
            assert going(who, method=method)[0] == 404
            assert ok(who, method=method)[0] == 404
        assert call("DELETE", f"/api/v1/cases/{CASE}", email=who)[0] == 404
    flag(monkeypatch, True)
    assert read(who=HELPER)[1]["case"]["status"] == "sent"
    assert read(who=HELPER)[1]["case"]["messages"] == []


# ------------------------------- Part 2: "I'm going", "The cat is OK", a close


def test_going_moves_the_case_once_and_taking_it_back_never_moves_it_back(desk):
    open_case()
    status, answer = going(THIRD)
    assert status == 200, answer
    case = answer["case"]
    third, fourth = desk["me"][THIRD], desk["me"][FOURTH]
    assert case["status"] == "going" and case["goingByMe"] is True
    assert case["going"] == [{"userId": third["userId"], "displayName": third["displayName"]}]
    assert [h["status"] for h in case["history"]] == ["sent", "going"]
    # The same call again is once; a second person adds a name, not a step.
    assert going(THIRD)[1]["case"]["history"] == case["history"]
    case = going(FOURTH)[1]["case"]
    assert {w["userId"] for w in case["going"]} == {third["userId"], fourth["userId"]}
    assert [h["status"] for h in case["history"]] == ["sent", "going"]
    # Everyone reads who is going; the reporter too.
    theirs = read(who=HELPER)[1]["case"]
    assert len(theirs["going"]) == 2 and theirs["goingByMe"] is False
    # Taken back: off the list, the status stays.
    case = going(THIRD, method="DELETE")[1]["case"]
    assert [w["userId"] for w in case["going"]] == [fourth["userId"]]
    assert case["goingByMe"] is False and case["status"] == "going"
    case = going(FOURTH, method="DELETE")[1]["case"]
    assert case["going"] == [] and case["status"] == "going"
    # Taking back what was never said is the case as it is.
    assert going(FOURTH, method="DELETE")[0] == 200
    assert "goingBy" not in stored(desk)


def test_going_from_seen_and_on_a_closed_case(desk):
    open_case()
    assert read(who=FOURTH)[1]["case"]["status"] == "seen"
    case = going(THIRD)[1]["case"]
    assert [h["status"] for h in case["history"]] == ["sent", "seen", "going"]
    assert close("vet")[0] == 200
    for method in ("PUT", "DELETE"):
        status, answer = going(FOURTH, method=method)
        assert (status, answer["code"]) == (409, "closed")
        assert answer["case"]["outcome"] == "vet"
    status, answer = going(case_id=str(ULID()))
    assert (status, answer["code"]) == (404, "gone")


def test_the_reporters_going_is_refused_and_never_names_them(desk):
    # Every member reads who is going by name; the reporter's would say
    # who reported the case, which is an admin's alone.
    open_case()
    status, answer = going(HELPER)
    assert (status, answer["code"]) == (409, "own_case")
    assert "goingBy" not in stored(desk)
    assert stored(desk)["status"] == "sent"
    # Someone else's still moves it, and the list never holds the reporter.
    case = going(THIRD)[1]["case"]
    assert case["status"] == "going"
    assert going(HELPER)[0] == 409
    reporter = user_id(desk, HELPER)
    assert reporter not in stored(desk)["goingBy"]
    assert all(w["userId"] != reporter for w in read()[1]["case"]["going"])


def test_one_ok_leaves_it_open_and_a_second_persons_closes_it(desk):
    open_case(place={"lat": 31.2625371, "lon": 34.8019994, "accuracyM": 8})
    status, answer = ok(THIRD)
    assert status == 200, answer
    case = answer["case"]
    assert case["status"] == "sent" and case["outcome"] is None and case["okByMe"] is True
    third = desk["me"][THIRD]
    assert case["ok"] == [{"userId": third["userId"], "displayName": third["displayName"]}]
    # The same person twice is one.
    assert ok(THIRD)[1]["case"]["status"] == "sent"
    assert len(stored(desk)["okBy"]) == 1
    assert "accuracyM" in stored(desk)["place"]
    # A second person: closed as the cat is OK, the place rounded.
    case = ok(FOURTH)[1]["case"]
    assert (case["status"], case["outcome"]) == ("closed", "ok")
    assert len(case["ok"]) == 2
    item = stored(desk)
    assert item["place"] == {"lat": Decimal("31.263"), "lon": Decimal("34.802")}
    assert item["GSI2PK"] == "CASES#closed" and item["closedAt"]
    assert [h["status"] for h in item["history"]] == ["sent", "closed"]
    assert item["history"][-1]["by"] == desk["me"][FOURTH]["userId"]
    # Off the open list, on the closed one; a third is too late.
    assert listed()[1]["cases"] == []
    status, answer = ok(ADMIN)
    assert (status, answer["code"]) == (409, "closed")
    status, answer = ok(THIRD, method="DELETE")
    assert (status, answer["code"]) == (409, "closed")


def test_the_reporters_ok_is_refused_and_does_not_count(desk):
    open_case()
    status, answer = ok(HELPER)
    assert (status, answer["code"]) == (409, "own_case")
    assert ok(THIRD)[1]["case"]["status"] == "sent"
    assert ok(HELPER)[0] == 409
    assert "okBy" in stored(desk) and len(stored(desk)["okBy"]) == 1


def test_an_ok_taken_back_before_the_second_leaves_it_open(desk):
    open_case()
    assert ok(THIRD)[0] == 200
    case = ok(THIRD, method="DELETE")[1]["case"]
    assert case["ok"] == [] and case["okByMe"] is False
    assert ok(FOURTH)[1]["case"]["status"] == "sent"
    assert "okBy" in stored(desk) and len(stored(desk)["okBy"]) == 1
    # Said again, it is the second.
    assert ok(THIRD)[1]["case"]["outcome"] == "ok"


def test_only_an_admin_uses_the_status_route_with_every_outcome(desk):
    from common import cases

    open_case()
    for who in (HELPER, THIRD):
        status, answer = close("vet", who=who)
        assert (status, answer["code"]) == (403, "admins_only"), who
    for outcome in cases.OUTCOMES:
        case_id = str(ULID())
        open_case(caseId=case_id)
        status, answer = close(outcome, case_id=case_id)
        assert status == 200, (outcome, answer)
        assert (answer["case"]["status"], answer["case"]["outcome"]) == ("closed", outcome)
        assert answer["case"]["history"][-1]["by"]["userId"] == user_id(desk, ADMIN)
    # `seen` and `going` are no longer set here; closing needs an outcome.
    refused = {
        "seen": move("seen"),
        "going": move("going"),
        "sent": move("sent"),
        "closed with no outcome": move("closed"),
        "an unknown outcome": close("eaten"),
    }
    for what, (status, answer) in refused.items():
        assert status == 400, (what, answer)
    # The same close again is once; another outcome is 409 with the case.
    assert close("cared_for")[0] == 200
    again = close("cared_for")
    assert again[0] == 200 and len(again[1]["case"]["history"]) == 2
    status, answer = close("treated")
    assert (status, answer["code"]) == (409, "closed")
    assert answer["case"]["outcome"] == "cared_for"
    status, answer = close("vet", case_id=str(ULID()))
    assert (status, answer["code"]) == (404, "gone")


def test_two_people_racing_on_the_second_ok_end_in_one_close(desk, monkeypatch):
    open_case()
    assert ok(THIRD)[0] == 200
    before = stored(desk)  # one OK: what FOURTH read
    assert ok(ADMIN)[1]["case"]["outcome"] == "ok"
    stale_once(monkeypatch, before)
    status, answer = ok(FOURTH)
    assert (status, answer["code"]) == (409, "closed"), answer
    assert answer["case"]["outcome"] == "ok"
    item = stored(desk)
    assert len(item["okBy"]) == 2 and user_id(desk, FOURTH) not in item["okBy"]
    assert [h["status"] for h in item["history"]] == ["sent", "closed"]


def test_two_first_oks_at_once_close_it_all_the_same(desk, monkeypatch):
    open_case()
    before = stored(desk)  # nobody has said it: what THIRD read
    assert ok(FOURTH)[1]["case"]["status"] == "sent"
    stale_once(monkeypatch, before)
    status, answer = ok(THIRD)
    assert status == 200, answer
    assert (answer["case"]["status"], answer["case"]["outcome"]) == ("closed", "ok")


def test_an_ok_against_an_admins_close_and_the_other_way(desk, monkeypatch):
    open_case()
    assert ok(THIRD)[0] == 200
    before = stored(desk)
    assert close("vet")[0] == 200
    stale_once(monkeypatch, before)
    status, answer = ok(FOURTH)
    assert (status, answer["code"]) == (409, "closed")
    assert answer["case"]["outcome"] == "vet"

    # The admin read it open; the second OK closed it first.
    other = str(ULID())
    open_case(caseId=other)
    assert ok(THIRD, case_id=other)[0] == 200
    before = stored(desk, other)
    assert ok(FOURTH, case_id=other)[1]["case"]["outcome"] == "ok"
    real = handler._case_item
    reads = iter([before])
    monkeypatch.setattr(handler, "_case_item", lambda case_id: next(reads, None) or real(case_id))
    status, answer = close("not_found", case_id=other)
    assert (status, answer["code"]) == (409, "closed"), answer
    assert answer["case"]["outcome"] == "ok"


def test_nothing_but_a_member_moves_a_case(desk):
    """The app never says someone is going unless a person said so: the
    reporter reading, the list, and messages move nothing."""
    open_case()
    read(who=HELPER)
    for who in (HELPER, THIRD, FOURTH, ADMIN):
        listed(who)
    say("Is anyone coming?")
    assert read(who=HELPER)[1]["case"]["status"] == "sent"


def test_the_second_false_report_stops_the_person_and_an_admin_lifts_it(desk):
    helper = user_id(desk, HELPER)
    first, second, third = (str(ULID()) for _ in range(3))
    open_case(caseId=first)
    open_case(caseId=second)
    assert read(second, who=ADMIN)[1]["case"]["falseReports"] == 0
    assert close("false_report", case_id=first)[0] == 200
    assert read(second, who=ADMIN)[1]["case"]["falseReports"] == 1
    info = call("GET", "/api/v1/cases/info", email=HELPER)[1]
    assert (info["ready"], info["stopped"]) == (True, False)

    assert close("false_report", case_id=second)[0] == 200
    profile = desk["social"].get_item(Key={"PK": f"USER#{helper}", "SK": "PROFILE"})["Item"]
    assert profile["casesStopped"] is True and int(profile["casesFalseReports"]) == 2
    info = call("GET", "/api/v1/cases/info", email=HELPER)[1]
    assert (info["ready"], info["stopped"]) == (False, True)
    assert info["number"] == NUMBER  # still there: it is for an emergency
    status, answer = call("POST", "/api/v1/cases", body(caseId=third), email=HELPER)
    assert (status, answer["code"]) == (403, "stopped")
    # They still read cases; the same request as before is still answered
    # with its case.
    assert read(first, who=HELPER)[0] == 200
    assert call("POST", "/api/v1/cases", body(caseId=first), email=HELPER)[0] == 200

    # The desk sees the stop, and a user cannot lift it.
    on_desk = {p["email"]: p for p in desk_call("GET", "/api/people")[1]["people"]}
    assert on_desk[HELPER]["casesStopped"] is True
    assert on_desk[THIRD]["casesStopped"] is False
    assert desk_call("PUT", f"/api/people/{helper}/cases", {"stopped": False}, email=HELPER)[0] == 403
    assert desk_call("PUT", f"/api/people/{helper}/cases", {"stopped": True})[0] == 400
    assert desk_call("PUT", f"/api/people/{helper}/cases", {"stopped": "no"})[0] == 400
    assert call("GET", "/api/v1/cases/info", email=HELPER)[1]["stopped"] is True

    status, answer = desk_call("PUT", f"/api/people/{helper}/cases", {"stopped": False})
    assert status == 200, answer
    assert answer == {"userId": helper, "casesStopped": False}
    info = call("GET", "/api/v1/cases/info", email=HELPER)[1]
    assert (info["ready"], info["stopped"]) == (True, False)
    open_case(caseId=third)
    # The count stays: the next false report stops them again.
    assert close("false_report", case_id=third)[0] == 200
    assert call("GET", "/api/v1/cases/info", email=HELPER)[1]["stopped"] is True


def test_the_stop_is_never_sent_to_the_person_or_other_members(desk):
    for case_id in (str(ULID()), str(ULID())):
        open_case(caseId=case_id)
        assert close("false_report", case_id=case_id)[0] == 200
    helper = user_id(desk, HELPER)
    for answer in (
        call("GET", "/api/v1/me", email=HELPER)[1],
        call("GET", f"/api/v1/users/{helper}", email=THIRD)[1],
    ):
        text = json.dumps(answer)
        assert "casesStopped" not in text and "casesFalseReports" not in text


# ----------------------------------------------------- messages on a case


def test_every_member_writes_and_the_reporters_messages_name_nobody(desk):
    open_case()
    ids = [str(ULID()) for _ in range(3)]
    status, answer = say("  It is under the bench.  ", message_id=ids[0])
    assert status == 200, answer
    mine = answer["message"]
    assert mine["text"] == "It is under the bench."
    assert (mine["from"], mine["mine"], mine["messageId"]) == ("reporter", True, ids[0])
    assert mine["name"] is None
    assert say("On my way, ten minutes.", who=FOURTH, message_id=ids[1])[0] == 200
    assert say("Thank you!\nI will wait.", message_id=ids[2])[0] == 200

    helper, fourth = desk["me"][HELPER], desk["me"][FOURTH]
    for who in (HELPER, THIRD, FOURTH):
        messages = read(who=who)[1]["case"]["messages"]
        assert [m["messageId"] for m in messages] == ids, who
        assert [m["from"] for m in messages] == ["reporter", "member", "reporter"]
        assert [m["mine"] for m in messages] == [who == HELPER, who == FOURTH, who == HELPER]
        assert messages[1]["name"] == fourth["displayName"]
        assert messages[0]["name"] is None and messages[2]["name"] is None
        assert set(messages[0]) == {"messageId", "from", "name", "text", "at", "mine"}
        text = json.dumps(messages)
        assert HELPER not in text and FOURTH not in text  # no address, ever
        assert helper["userId"] not in text
    # An admin, who sees the reporter anyway, reads their name.
    messages = read(who=ADMIN)[1]["case"]["messages"]
    assert messages[0]["name"] == helper["displayName"]
    # On the reporter's list too.
    assert len(call("GET", "/api/v1/cases/mine", email=HELPER)[1]["cases"][0]["messages"]) == 3


def test_a_member_with_no_mark_writes_too(desk):
    open_case()
    assert say("hello")[0] == 200
    status, answer = say("me too", who=THIRD)
    assert status == 200, answer
    assert answer["message"]["from"] == "member"
    assert len(read(who=HELPER)[1]["case"]["messages"]) == 2


def test_a_closed_case_refuses_messages(desk):
    open_case()
    sent = str(ULID())
    assert say("first", message_id=sent)[0] == 200
    assert close("vet")[0] == 200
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
    assert say("another member's", who=FOURTH)[0] == 200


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
