"""Cases (H1, 2): the number to call, opening a case, and the reporter
reading it (09-cases.md, "What a case holds", "Moderation", "The small
circle"; the owner's CA3, CA4, CA7, CA8, CA11).

Runs the member API and the desk's API together, on made-up people and a
made-up number (555 numbers are never anyone's).
"""

import json
import logging

import pytest
from ulid import ULID

import tests.admin.test_handler  # noqa: F401  (the env the desk's API reads, set at import)
from admin import handler as desk

from .test_cases import flag, mark
from .test_friends import THIRD, people  # noqa: F401  (the fixture)
from .test_me import ADMIN, HELPER, aws, call  # noqa: F401  (the fixture)
from .test_posts import CAT, OTHER_SESSION, PHOTOS, SESSION, campus  # noqa: F401
from .test_reports import desk_call, world  # noqa: F401  (the fixture)

NUMBER = "+1 (555) 010-0199"
LABEL = "The campus vet, made up"
CASE = "01JD0000000000000000000CS1"


@pytest.fixture
def circle(world, monkeypatch):  # noqa: F811
    """The flag on, HELPER and THIRD in the circle, a number set."""
    flag(monkeypatch, True)
    for who in (HELPER, THIRD):
        assert mark(world, who, member=True)[0] == 200
    assert settings_put(NUMBER, LABEL)[0] == 200
    return world


def settings_put(number, label="", by=ADMIN):
    return desk_call("PUT", "/api/cases/settings", {"number": number, "label": label}, email=by)


def body(**over):
    return {
        "caseId": CASE,
        "sessionId": SESSION,
        "photoIds": PHOTOS,
        "kinds": ["limping", "hurt"],
        "text": "  Under the bench\nby the library.  ",
        "urgency": "today",
        "canStay": "back",
        "catId": CAT,
        **over,
    }


def unsigned(answer):
    """An answer with each address's signature taken off.

    A photo's address is signed with the time, so two calls a second
    apart answer the same photo with different addresses (it failed
    `main` on 2026-12-01). Comparing two answers compares what they
    say: the address up to its query, every other field whole.
    """
    if isinstance(answer, dict):
        return {key: unsigned(value) for key, value in answer.items()}
    if isinstance(answer, (list, tuple)):
        return type(answer)(unsigned(value) for value in answer)
    if isinstance(answer, str) and answer.startswith("https://") and "?" in answer:
        return answer.split("?")[0]
    return answer


def open_case(who=HELPER, **over):
    return call("POST", "/api/v1/cases", body(**over), email=who)


def test_a_member_opens_a_case_and_reads_it_back(circle):
    status, info = call("GET", "/api/v1/cases/info", email=HELPER)
    assert (status, info) == (
        200,
        {"ready": True, "stopped": False, "number": NUMBER, "label": LABEL},
    )

    status, answer = open_case()
    assert status == 200, answer
    case = answer["case"]
    assert case["caseId"] == CASE and case["sessionId"] == SESSION
    assert case["status"] == "sent"
    # One order, the form's, whatever order they were sent in.
    assert case["kinds"] == ["hurt", "limping"]
    assert case["text"] == "Under the bench\nby the library."
    assert (case["urgency"], case["canStay"]) == ("today", "back")
    assert case["cat"]["catId"] == CAT and case["cat"]["name"] == "Simba"
    assert [p["photoId"] for p in case["photos"]] == PHOTOS
    assert all("derived/" in p["thumb"] and "derived/" in p["medium"] for p in case["photos"])
    assert [h["status"] for h in case["history"]] == ["sent"]
    assert set(case["history"][0]) == {"status", "at"}  # never who, to the reporter
    assert case["outcome"] is None
    assert case["call"] == {"number": NUMBER, "label": LABEL}

    # Later reads say the same, but for the photos' signatures, which carry
    # the time (`unsigned`): this one failed `main`'s deploy on 2026-12-01
    # when the two reads fell in different seconds.
    status, read = call("GET", f"/api/v1/cases/{CASE}", email=HELPER)
    assert status == 200 and unsigned(read) == unsigned({"case": case})
    status, mine = call("GET", "/api/v1/cases/mine", email=HELPER)
    assert status == 200 and unsigned(mine["cases"]) == unsigned([case])

    # Stored: who and when, no place, and nothing written to the dataset.
    item = circle["social"].get_item(Key={"PK": f"CASE#{CASE}", "SK": "META"})["Item"]
    me = circle["me"][HELPER]["userId"]
    assert item["reporterId"] == me and item["history"][0]["by"] == me
    assert not {k for k in item if "lat" in k.lower() or "lon" in k.lower() or "region" in k.lower()}
    assert not [i for i in circle["data"].scan()["Items"] if "CASE" in json.dumps(i, default=str)]


def test_the_same_case_id_twice_is_one_case(circle):
    first = open_case()
    assert first[0] == 200
    again = open_case(text="something else")
    assert unsigned(again) == unsigned(first)
    assert len(call("GET", "/api/v1/cases/mine", email=HELPER)[1]["cases"]) == 1
    # Someone else's id is not theirs to answer with.
    status, refused = open_case(who=THIRD)
    assert status == 409, refused


def test_a_member_lists_their_cases_newest_first(circle):
    ids = [str(ULID()) for _ in range(2)]
    for case_id in ids:
        assert open_case(caseId=case_id)[0] == 200
    listed = call("GET", "/api/v1/cases/mine", email=HELPER)[1]["cases"]
    assert [c["caseId"] for c in listed] == ids[::-1]
    assert call("GET", "/api/v1/cases/mine", email=THIRD)[1]["cases"] == []


ROUTES = (
    ("GET", "/api/v1/cases/info"),
    ("GET", "/api/v1/cases/mine"),
    ("POST", "/api/v1/cases"),
    ("GET", f"/api/v1/cases/{CASE}"),
)


def every_route(who):
    return {path: call(method, path, body(), email=who) for method, path in ROUTES}


def test_without_the_mark_or_with_the_flag_off_every_route_is_404(circle, monkeypatch):
    assert open_case()[0] == 200
    # A member of the app with no mark.
    assert mark(circle, THIRD, member=False)[0] == 200
    for path, (status, answer) in every_route(THIRD).items():
        assert (status, answer.get("code")) == (404, "not_found"), path
    # A responder is not in the circle by that alone: they open nothing
    # and have no list of their own, though they read every case (H1, 3).
    assert mark(circle, THIRD, responder=True)[0] == 200
    answers = every_route(THIRD)
    assert answers.pop(f"/api/v1/cases/{CASE}")[0] == 200
    assert all(s == 404 for s, _ in answers.values())
    # The flag off: nobody, the reporter and an admin included.
    flag(monkeypatch, False)
    for who in (HELPER, ADMIN):
        for path, (status, _) in every_route(who).items():
            assert status == 404, (who, path)


def test_no_number_set_is_not_ready(circle):
    assert settings_put("")[0] == 200
    assert call("GET", "/api/v1/cases/info", email=HELPER)[1] == {
        "ready": False,
        "stopped": False,
        "number": None,
        "label": None,
    }
    status, answer = open_case()
    assert (status, answer["code"]) == (409, "not_ready")
    assert call("GET", "/api/v1/cases/mine", email=HELPER)[1]["cases"] == []


def test_the_fourth_case_of_a_day_is_rate_limited(circle):
    for _ in range(3):
        assert open_case(caseId=str(ULID()))[0] == 200
    status, answer = open_case(caseId=str(ULID()))
    assert (status, answer["code"]) == (429, "rate_limited")
    assert answer["retryAfter"] > 0
    assert len(call("GET", "/api/v1/cases/mine", email=HELPER)[1]["cases"]) == 3


def test_what_is_refused(circle):
    elsewhere = "01JD0000000000000000000PH9"
    circle["data"].put_item(
        Item={
            "PK": f"PHOTO#{elsewhere}",
            "SK": "META",
            "photoId": elsewhere,
            "sessionId": OTHER_SESSION,
            "status": "unlabeled",
            "mediaType": "photo",
        }
    )
    seven = [str(ULID()) for _ in range(7)]
    refused = {
        "someone else's encounter": (open_case(sessionId=OTHER_SESSION), 403),
        "a photo of another encounter": (open_case(photoIds=[PHOTOS[0], elsewhere]), 400),
        "seven photos": (open_case(photoIds=seven), 400),
        "no photo": (open_case(photoIds=[]), 400),
        "the same photo twice": (open_case(photoIds=[PHOTOS[0], PHOTOS[0]]), 400),
        "an unknown kind": (open_case(kinds=["hurt", "grumpy"]), 400),
        "no kind": (open_case(kinds=[]), 400),
        "281 characters": (open_case(text="x" * 281), 400),
        "an unknown urgency": (open_case(urgency="soon"), 400),
        "an unknown canStay": (open_case(canStay="maybe"), 400),
        "a cat that does not exist": (open_case(catId="01JD0000000000000000000CA9"), 400),
        "a case id that is not a ULID": (open_case(caseId="not-a-ulid"), 400),
    }
    for what, ((status, answer), expected) in refused.items():
        assert status == expected, (what, answer)
    # Exactly 280 characters, and no cat, are fine.
    status, answer = open_case(text="x" * 280, catId=None)
    assert status == 200, answer
    assert answer["case"]["cat"] is None
    # A photo whose record has not been written yet: later, not never.
    status, answer = open_case(caseId=str(ULID()), photoIds=[str(ULID())])
    assert (status, answer["code"]) == (425, "uploading")


def test_the_terms_come_first(circle):
    me = circle["me"][HELPER]["userId"]
    circle["social"].update_item(
        Key={"PK": f"USER#{me}", "SK": "PROFILE"},
        UpdateExpression="REMOVE termsVersion",
    )
    status, answer = open_case()
    assert (status, answer["code"]) == (403, "terms_required")


def test_another_member_cannot_read_the_case(circle):
    assert open_case()[0] == 200
    status, answer = call("GET", f"/api/v1/cases/{CASE}", email=THIRD)
    assert (status, answer["code"]) == (404, "gone")
    # An admin is a responder with the flag on (H1, 3): they read it, but
    # it is not on their own list.
    assert call("GET", f"/api/v1/cases/{CASE}", email=ADMIN)[0] == 200
    for who in (THIRD, ADMIN):
        assert call("GET", "/api/v1/cases/mine", email=who)[1]["cases"] == []
    # Nothing there is the same answer as someone else's.
    status, answer = call("GET", f"/api/v1/cases/{ULID()}", email=HELPER)
    assert (status, answer["code"]) == (404, "gone")


def test_the_desk_sets_reads_and_clears_the_number(world, monkeypatch):  # noqa: F811
    flag(monkeypatch, True)
    assert desk_call("GET", "/api/cases/settings") == (
        200,
        {"number": "", "label": "", "setBy": None, "setAt": None},
    )
    status, answer = settings_put(f"  {NUMBER}  ", f" {LABEL}\u202e ")
    assert status == 200, answer
    assert (answer["number"], answer["label"], answer["setBy"]) == (NUMBER, LABEL, ADMIN)
    assert desk_call("GET", "/api/cases/settings")[1]["number"] == NUMBER

    for bad in ("call the vet", "1" * 41, "+-()", 972):
        status, _ = settings_put(bad)
        assert status == 400, bad
    assert settings_put(NUMBER, "x" * 61)[0] == 400
    assert desk_call("GET", "/api/cases/settings")[1]["number"] == NUMBER

    status, answer = settings_put("", "anything")
    assert status == 200 and (answer["number"], answer["label"]) == ("", "")
    assert desk_call("GET", "/api/cases/settings")[1]["number"] == ""


def test_only_an_admin_sets_or_reads_the_number(world, monkeypatch):  # noqa: F811
    flag(monkeypatch, True)
    assert settings_put(NUMBER, by=HELPER)[0] == 403
    assert desk_call("GET", "/api/cases/settings", email=HELPER)[0] == 403
    assert desk_call("GET", "/api/cases/settings")[1]["number"] == ""
    # With the app closed on the account there is nothing to set.
    monkeypatch.setattr(desk, "SOCIAL", False)
    assert settings_put(NUMBER)[0] == 404


def test_the_number_appears_in_no_log_line(world, monkeypatch, caplog):  # noqa: F811
    # INFO: the level the Lambdas log at (below it, boto's own debug lines
    # print every request, which no Lambda turns on).
    caplog.set_level(logging.INFO)
    flag(monkeypatch, True)
    assert mark(world, HELPER, member=True)[0] == 200
    assert settings_put(NUMBER, LABEL)[0] == 200
    assert settings_put("+1 555 000 1234x")[0] == 400  # refused: still not logged
    assert open_case()[0] == 200
    call("GET", f"/api/v1/cases/{CASE}", email=HELPER)
    call("GET", "/api/v1/cases/info", email=HELPER)
    desk_call("GET", "/api/cases/settings")
    assert settings_put("")[0] == 200
    logged = caplog.text
    assert "set the number to call" in logged and "cleared the number" in logged
    assert ADMIN in logged  # who set it
    for piece in ("555", "010-0199", "0199", "1234"):
        assert piece not in logged, piece
    assert f"case={CASE}" in logged


def test_moderation_never_holds_a_case(circle, monkeypatch):
    """CA8: a case asks no check and waits on none; it is `sent` at once,
    with no moderation run written."""
    status, answer = open_case(kinds=["hurt"], text="bleeding from the leg")
    assert status == 200 and answer["case"]["status"] == "sent"
    keys = {i["PK"].split("#")[0] for i in circle["social"].scan()["Items"]}
    assert "MOD" not in keys
