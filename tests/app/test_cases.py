"""Cases (H1, 1): the circle and the responders, two marks an admin sets
on a person from the desk (09-cases.md, CA1 and CA11). The desk's API sets
them; the member API tells a person only their own, and only while the
account's `cases` flag is on.

Runs the member API and the desk's API together, on made-up people.
"""

import json

import tests.admin.test_handler  # noqa: F401  (the env the desk's API reads, set at import)
from admin import handler as desk
from app import handler

from .test_bans import ban, people_list, unban
from .test_friends import THIRD, accept, feed, friends_of, people  # noqa: F401  (the fixture)
from .test_me import ADMIN, HELPER, aws, call  # noqa: F401  (the fixture)
from .test_posts import campus  # noqa: F401  (the fixture)
from .test_reports import FOURTH, desk_call, world  # noqa: F401  (the fixture)


def mark(world, who, by=ADMIN, **body):  # noqa: F811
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


def test_an_admin_sets_and_clears_each_mark(world, monkeypatch):  # noqa: F811
    flag(monkeypatch, True)
    helper = world["me"][HELPER]["userId"]
    listed = people_list()[HELPER]
    assert (listed["casesMember"], listed["casesResponder"]) == (False, False)

    assert mark(world, HELPER, member=True) == (
        200,
        {"userId": helper, "casesMember": True, "casesResponder": False, "casesStopped": False},
    )
    # A key left out leaves its mark as it is.
    assert mark(world, HELPER, responder=True)[1]["casesMember"] is True
    listed = people_list()[HELPER]
    assert (listed["casesMember"], listed["casesResponder"]) == (True, True)
    assert my_cases(HELPER) == {"member": True, "responder": True}

    assert mark(world, HELPER, member=False)[1] == {
        "userId": helper,
        "casesMember": False,
        "casesResponder": True,
        "casesStopped": False,
    }
    assert my_cases(HELPER) == {"member": False, "responder": True}
    assert mark(world, HELPER, responder=False)[1]["casesResponder"] is False
    assert my_cases(HELPER) == {"member": False, "responder": False}
    # Nothing asked: the marks as they are.
    assert mark(world, HELPER)[1] == {
        "userId": helper,
        "casesMember": False,
        "casesResponder": False,
        "casesStopped": False,
    }
    # Who set it is kept, by address, as for a ban.
    profile = world["social"].get_item(Key={"PK": f"USER#{helper}", "SK": "PROFILE"})["Item"]
    assert profile["casesSetBy"] == ADMIN
    # Neither is a role.
    assert call("GET", "/api/v1/me", email=HELPER)[1]["role"] == "user"


def test_the_flag_off_says_false_whatever_the_marks(world, monkeypatch):  # noqa: F811
    flag(monkeypatch, False)
    assert mark(world, HELPER, member=True, responder=True)[0] == 200
    assert my_cases(HELPER) == {"member": False, "responder": False}
    assert my_cases(ADMIN) == {"member": False, "responder": False}
    assert desk_call("GET", "/api/people")[1]["casesOn"] is False
    # On: the marks, and an admin is both without any.
    flag(monkeypatch, True)
    assert my_cases(HELPER) == {"member": True, "responder": True}
    assert my_cases(THIRD) == {"member": False, "responder": False}
    assert my_cases(ADMIN) == {"member": True, "responder": True}
    assert desk_call("GET", "/api/people")[1]["casesOn"] is True


def test_who_may_not_set_a_mark_and_on_whom(world, monkeypatch):  # noqa: F811
    flag(monkeypatch, True)
    # A user sets nothing, on others or on themselves.
    assert mark(world, FOURTH, by=HELPER, member=True)[0] == 403
    assert mark(world, HELPER, by=HELPER, responder=True)[0] == 403
    assert people_list()[FOURTH]["casesMember"] is False
    # Nobody, and a mark that is not true or false.
    nobody = "01JD0000000000000000000XXX"
    assert desk_call("PUT", f"/api/people/{nobody}/cases", {"member": True})[0] == 404
    assert mark(world, HELPER, member="yes")[0] == 400
    assert people_list()[HELPER]["casesMember"] is False
    # With the app closed on the account there is nobody to mark.
    monkeypatch.setattr(desk, "SOCIAL", False)
    assert mark(world, HELPER, member=True)[0] == 404


def test_a_banned_or_departing_person_can_lose_a_mark_but_not_gain_one(world, monkeypatch):  # noqa: F811
    flag(monkeypatch, True)
    assert mark(world, HELPER, responder=True)[0] == 200
    ban(world, HELPER)
    status, body = mark(world, HELPER, member=True)
    assert status == 409, body
    assert people_list()[HELPER]["casesMember"] is False
    assert mark(world, HELPER, responder=False)[1]["casesResponder"] is False
    unban(world, HELPER)
    assert mark(world, HELPER, member=True)[0] == 200

    third = world["me"][THIRD]["userId"]
    world["social"].update_item(
        Key={"PK": f"USER#{third}", "SK": "PROFILE"},
        UpdateExpression="SET #s = :d",
        ExpressionAttributeNames={"#s": "status"},
        ExpressionAttributeValues={":d": "deleting"},
    )
    assert mark(world, THIRD, responder=True)[0] == 409


def test_the_marks_are_never_sent_to_another_member(world, monkeypatch):  # noqa: F811
    flag(monkeypatch, True)
    accept(world, HELPER, THIRD)
    mark(world, HELPER, member=True, responder=True)
    helper = world["me"][HELPER]["userId"]
    answers = [
        call("GET", f"/api/v1/users/{helper}", email=THIRD)[1],
        friends_of(THIRD),
        feed(THIRD),
    ]
    assert answers[1]["people"], "the friend is listed"
    for answer in answers:
        text = json.dumps(answer)
        assert "casesMember" not in text and "casesResponder" not in text
        assert '"cases"' not in text
