"""Cases (H1, 1, as H6 reshaped it): no circle and no responders
(09-cases.md, "The flag, and no circle"; the owner's CA1 and CA11 of
2026-12-01). The account's `cases` flag alone opens cases to every member;
the two marks H1 set from the desk are retired, and the desk's route that
set them ignores those keys. `GET /me` keeps answering the iPhone app on
`main` until H7.

Runs the member API and the desk's API together, on made-up people.
"""

import json

import tests.admin.test_handler  # noqa: F401  (the env the desk's API reads, set at import)
from admin import handler as desk
from app import handler

from .test_bans import people_list
from .test_friends import THIRD, accept, feed, friends_of, people  # noqa: F401  (the fixture)
from .test_me import ADMIN, HELPER, aws, call  # noqa: F401  (the fixture)
from .test_posts import campus  # noqa: F401  (the fixture)
from .test_reports import FOURTH, desk_call, world  # noqa: F401  (the fixture)


def mark(world, who, by=ADMIN, **body):  # noqa: F811
    """The desk's `PUT /api/people/{id}/cases`: since H6 only `stopped`."""
    user_id = world["me"][who]["userId"]
    return desk_call("PUT", f"/api/people/{user_id}/cases", body, email=by)


def my_cases(who):
    status, me = call("GET", "/api/v1/me", email=who)
    assert status == 200, me
    return me["cases"]


def flag(monkeypatch, on):
    flags = {"social": True, "cases": True} if on else {"social": True}
    monkeypatch.setattr(handler, "FLAGS", flags)
    monkeypatch.setattr(desk, "FLAGS", flags)


def test_every_member_may_use_cases_with_the_flag_on(world, monkeypatch):  # noqa: F811
    flag(monkeypatch, True)
    for who in (HELPER, THIRD, FOURTH):
        assert my_cases(who) == {"member": True, "responder": False, "open": True, "alerts": False}, who
    # An admin also closes a case alone: `responder` until H7 reads `open`.
    assert my_cases(ADMIN) == {"member": True, "responder": True, "open": True, "alerts": False}
    # Neither is a role.
    assert call("GET", "/api/v1/me", email=HELPER)[1]["role"] == "user"


def test_the_flag_off_says_false_for_everyone(world, monkeypatch):  # noqa: F811
    flag(monkeypatch, False)
    for who in (HELPER, ADMIN):
        assert my_cases(who) == {"member": False, "responder": False, "open": False, "alerts": False}
    assert desk_call("GET", "/api/people")[1]["casesOn"] is False
    flag(monkeypatch, True)
    assert desk_call("GET", "/api/people")[1]["casesOn"] is True


def test_the_old_marks_are_ignored_not_written(world, monkeypatch):  # noqa: F811
    """`member` and `responder` were the two marks (H1); a desk page that
    still sends them is answered, and nothing is written."""
    flag(monkeypatch, True)
    helper = world["me"][HELPER]["userId"]
    key = {"PK": f"USER#{helper}", "SK": "PROFILE"}
    before = world["social"].get_item(Key=key)["Item"]
    status, answer = mark(world, HELPER, member=True, responder=True)
    assert (status, answer) == (200, {"userId": helper, "casesStopped": False})
    after = world["social"].get_item(Key=key)["Item"]
    assert after == before
    assert "GSI1PK" not in after  # no responders' pointer
    listed = people_list()[HELPER]
    assert "casesMember" not in listed and "casesResponder" not in listed
    assert listed["casesStopped"] is False


def test_a_marked_profile_from_before_changes_nothing(world, monkeypatch):  # noqa: F811
    """A profile H1 marked keeps its attributes; nothing reads them."""
    flag(monkeypatch, True)
    third = world["me"][THIRD]["userId"]
    world["social"].update_item(
        Key={"PK": f"USER#{third}", "SK": "PROFILE"},
        UpdateExpression="SET casesMember = :f, casesResponder = :f",
        ExpressionAttributeValues={":f": False},
    )
    assert my_cases(THIRD) == {"member": True, "responder": False, "open": True, "alerts": False}


def test_who_may_not_lift_and_on_whom(world, monkeypatch):  # noqa: F811
    flag(monkeypatch, True)
    # A user lifts nothing, on others or on themselves.
    assert mark(world, FOURTH, by=HELPER, stopped=False)[0] == 403
    assert mark(world, HELPER, by=HELPER, stopped=False)[0] == 403
    # Nobody, and a stop that is not lifted.
    nobody = "01JD0000000000000000000XXX"
    assert desk_call("PUT", f"/api/people/{nobody}/cases", {"stopped": False})[0] == 404
    assert mark(world, HELPER, stopped=True)[0] == 400
    # With the app closed on the account there is nobody to lift.
    monkeypatch.setattr(desk, "SOCIAL", False)
    assert mark(world, HELPER, stopped=False)[0] == 404


def test_what_a_person_may_do_is_never_sent_to_another_member(world, monkeypatch):  # noqa: F811
    flag(monkeypatch, True)
    accept(world, HELPER, THIRD)
    helper = world["me"][HELPER]["userId"]
    answers = [
        call("GET", f"/api/v1/users/{helper}", email=THIRD)[1],
        friends_of(THIRD),
        feed(THIRD),
    ]
    assert answers[1]["people"], "the friend is listed"
    for answer in answers:
        text = json.dumps(answer)
        assert "casesStopped" not in text and '"cases"' not in text
