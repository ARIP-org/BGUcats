"""Cases (H6, 1, Part 3): the reporter deletes their case (09-cases.md,
"How a case ends"). It leaves every list, answers 404 `gone` to everyone,
and its place is erased (not rounded) in the same write; its messages go
with it. Its encounter and photos stay. It is no false report, and it
still counts against the three a day.

Runs the member API and the desk's API together, on made-up people.
"""

import pytest
from ulid import ULID

from .test_cases_open import CASE, body
from .test_cases_respond import (  # noqa: F401  (`desk`, the fixture)
    close,
    desk,
    going,
    listed,
    ok,
    open_case,
    read,
    say,
    stored,
    user_id,
)
from .test_friends import THIRD, people  # noqa: F401  (the fixture)
from .test_me import ADMIN, HELPER, aws, call  # noqa: F401  (the fixture)
from .test_posts import PHOTOS, SESSION, campus  # noqa: F401
from .test_reports import FOURTH, desk_call, world  # noqa: F401  (the fixture)

PLACE = {"lat": 31.2625371, "lon": 34.8019994, "accuracyM": 8}


def delete(who=HELPER, case_id=CASE):
    return call("DELETE", f"/api/v1/cases/{case_id}", email=who)


def test_the_reporter_deletes_it_and_it_is_gone_for_everyone(desk):  # noqa: F811
    open_case(place=PLACE)
    assert say("Under the bench.")[0] == 200
    assert say("On my way.", who=THIRD)[0] == 200
    assert going(THIRD)[0] == 200 and ok(FOURTH)[0] == 200

    status, answer = delete()
    assert (status, answer) == (200, {"deleted": CASE})

    for who in (HELPER, THIRD, ADMIN):
        status, answer = read(who=who)
        assert (status, answer["code"]) == (404, "gone"), who
        for state in ("open", "closed"):
            assert listed(who, state=state)[1]["cases"] == [], (who, state)
        assert call("GET", "/api/v1/cases/mine", email=who)[1]["cases"] == []

    item = stored(desk)
    # The place erased, not rounded; who was going and who said OK gone.
    assert "place" not in item and "goingBy" not in item and "okBy" not in item
    assert item["status"] == "deleted" and item["deletedAt"]
    assert item["GSI2PK"] == "CASES#deleted"
    assert item["reporterId"] == user_id(desk, HELPER)
    # Its messages go with it.
    left = desk["social"].query(
        KeyConditionExpression="PK = :pk AND begins_with(SK, :msg)",
        ExpressionAttributeValues={":pk": f"CASE#{CASE}", ":msg": "MSG#"},
    )["Items"]
    assert left == []
    # Its encounter and photos stay, as any encounter's do.
    assert desk["data"].get_item(Key={"PK": f"SESSION#{SESSION}", "SK": "META"}).get("Item")
    for photo_id in PHOTOS:
        assert desk["data"].get_item(Key={"PK": f"PHOTO#{photo_id}", "SK": "META"}).get("Item")


def test_the_same_call_twice_answers_the_same(desk):  # noqa: F811
    open_case()
    first = delete()
    assert delete() == first
    # Nothing acts on it any more.
    for status, answer in (
        say("still there?", who=THIRD),
        going(THIRD),
        ok(THIRD),
        close("vet"),
    ):
        assert (status, answer["code"]) == (404, "gone")
    # Opening it again with the same id does not bring it back.
    status, answer = call("POST", "/api/v1/cases", body(), email=HELPER)
    assert (status, answer["code"]) == (404, "gone")


def test_another_member_and_an_admin_are_refused(desk):  # noqa: F811
    open_case()
    for who in (THIRD, ADMIN):
        status, answer = delete(who)
        assert (status, answer["code"]) == (403, "not_yours"), who
    assert read(who=HELPER)[0] == 200
    # Once it is deleted, it is simply gone to them.
    assert delete()[0] == 200
    status, answer = delete(THIRD)
    assert (status, answer["code"]) == (404, "gone")
    status, answer = delete(case_id=str(ULID()))
    assert (status, answer["code"]) == (404, "gone")


def test_a_closed_case_is_deleted_too_and_its_rounded_place_erased(desk):  # noqa: F811
    open_case(place=PLACE)
    assert close("treated")[0] == 200
    assert "place" in stored(desk)
    assert delete()[0] == 200
    assert "place" not in stored(desk)
    assert listed(state="closed")[1]["cases"] == []


def test_a_deleted_case_is_no_false_report(desk):  # noqa: F811
    open_case()
    assert delete()[0] == 200
    other = str(ULID())
    open_case(caseId=other)
    assert read(other, who=ADMIN)[1]["case"]["falseReports"] == 0
    profile = desk["social"].get_item(
        Key={"PK": f"USER#{user_id(desk, HELPER)}", "SK": "PROFILE"}
    )["Item"]
    assert "casesFalseReports" not in profile


@pytest.fixture
def three_a_day(desk, monkeypatch):  # noqa: F811
    from app import handler

    monkeypatch.setattr(handler, "CASES_PER_DAY", 3)
    return desk


def test_deleting_is_no_way_around_the_three_a_day(three_a_day):
    for _ in range(3):
        case_id = str(ULID())
        open_case(caseId=case_id)
        assert delete(case_id=case_id)[0] == 200
    status, answer = call("POST", "/api/v1/cases", body(caseId=str(ULID())), email=HELPER)
    assert (status, answer["code"]) == (429, "rate_limited")
