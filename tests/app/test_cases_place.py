"""Cases (H1, the exact place, as H6 left it): a case holds the place the
phone gave while it is open, for admins only, and rounds it when it closes
(09-cases.md, "The exact place is new"; the owner's CA3). Showing it to
every member edits CLAUDE.md's rule and is the next issue, in the owner's
lane: until then no other member, and not the reporter, reads it.

Runs the member API and the desk's API together, on made-up people and a
made-up place. HELPER reports; THIRD and FOURTH are members.
"""

import json
import logging
from decimal import Decimal

import pytest

import tests.admin.test_handler  # noqa: F401  (the env the desk's API reads, set at import)

from .test_cases_open import CASE, body
from .test_cases_respond import desk, listed, move, ok, open_case  # noqa: F401  (the fixture)
from .test_cases_respond import read as read_as
from .test_friends import THIRD, people  # noqa: F401  (the fixture)
from .test_me import ADMIN, HELPER, aws, call  # noqa: F401  (the fixture)
from .test_posts import SESSION, campus  # noqa: F401
from .test_reports import FOURTH, world  # noqa: F401  (the fixture)

# Made up: seven decimals, as a phone gives them, and a fix of 6.5 m.
PLACE = {"lat": 31.2625371, "lon": 34.8019994, "accuracyM": 6.5}
ROUNDED = {"lat": 31.263, "lon": 34.802}


def read(case_id=CASE, who=ADMIN):
    return read_as(case_id, who=who)


def stored(state, case_id=CASE):
    return state["social"].get_item(Key={"PK": f"CASE#{case_id}", "SK": "META"})["Item"]


def encounter(state):
    return state["data"].get_item(Key={"PK": f"SESSION#{SESSION}", "SK": "META"}).get("Item")


def place_in(answer):
    """Whether any part of an answer carries the place's digits."""
    text = json.dumps(answer)
    return "2625371" in text or "8019994" in text or '"place"' in text


def test_an_admin_sees_the_place_exactly_as_sent(desk):  # noqa: F811
    before = encounter(desk)
    reporters = open_case(place=PLACE)
    # Stored as sent, not rounded.
    item = stored(desk)
    assert item["place"] == {
        "lat": Decimal("31.2625371"),
        "lon": Decimal("34.8019994"),
        "accuracyM": Decimal("6.5"),
    }
    # The admin's view, read alone and in the list.
    status, answer = read()
    assert status == 200, answer
    assert answer["case"]["place"] == PLACE
    assert listed(ADMIN)[1]["cases"][0]["place"] == PLACE
    # The reporter's own views never carry it: the answer to opening it,
    # reading it, their list, and the same request again.
    assert not place_in(reporters)
    assert not place_in(read(who=HELPER)[1])
    assert not place_in(call("GET", "/api/v1/cases/mine", email=HELPER)[1])
    assert not place_in(call("POST", "/api/v1/cases", body(place=PLACE), email=HELPER)[1])
    # Another member never, in this issue: not the case, not the list.
    assert not place_in(read(who=THIRD)[1]) and not place_in(listed(THIRD)[1])
    # The encounter keeps its own place exactly as it was.
    assert encounter(desk) == before


def test_closing_rounds_the_place_and_drops_the_accuracy(desk, monkeypatch):  # noqa: F811
    from app import handler

    open_case(place=PLACE)
    assert read(who=FOURTH)[1]["case"]["status"] == "seen"
    assert stored(desk)["place"]["accuracyM"] == Decimal("6.5")  # still open: exact

    writes = []
    real = handler.social_table.meta.client.transact_write_items

    def counted(**kwargs):
        writes.append(kwargs["TransactItems"])
        return real(**kwargs)

    monkeypatch.setattr(handler.social_table.meta.client, "transact_write_items", counted)
    status, answer = move("closed", "vet")
    assert status == 200, answer
    # One write closes it and rounds the place.
    assert len(writes) == 1 and len(writes[0]) == 1
    assert "place = :place" in writes[0][0]["Update"]["UpdateExpression"]
    item = stored(desk)
    assert item["status"] == "closed"
    assert item["place"] == {"lat": Decimal("31.263"), "lon": Decimal("34.802")}
    # A closed case gives admins the rounded place; the reporter never.
    assert answer["case"]["place"] == ROUNDED
    assert read()[1]["case"]["place"] == ROUNDED
    assert listed(ADMIN, state="closed")[1]["cases"][0]["place"] == ROUNDED
    assert not place_in(read(who=HELPER)[1])
    assert not place_in(read(who=THIRD)[1])


def test_two_oks_round_the_place_as_an_admins_close_does(desk):  # noqa: F811
    open_case(place=PLACE)
    assert ok(THIRD)[0] == 200
    assert stored(desk)["place"]["accuracyM"] == Decimal("6.5")
    assert ok(FOURTH)[1]["case"]["outcome"] == "ok"
    assert stored(desk)["place"] == {"lat": Decimal("31.263"), "lon": Decimal("34.802")}
    assert read()[1]["case"]["place"] == ROUNDED


def test_a_case_with_no_place_works_as_before(desk):  # noqa: F811
    open_case()
    assert "place" not in stored(desk)
    assert read()[1]["case"]["place"] is None
    assert not place_in(read(who=HELPER)[1])
    assert move("closed", "not_found")[0] == 200
    assert "place" not in stored(desk)
    assert read()[1]["case"]["place"] is None


@pytest.mark.parametrize(
    "place",
    [
        {"lat": 91, "lon": 34.8, "accuracyM": 5},
        {"lat": 31.2, "lon": -180.5, "accuracyM": 5},
        {"lat": "31.2", "lon": 34.8, "accuracyM": 5},
        {"lat": True, "lon": 34.8, "accuracyM": 5},
        {"lat": 31.2, "lon": 34.8},
        {"lat": 31.2, "lon": 34.8, "accuracyM": 0},
        {"lat": 31.2, "lon": 34.8, "accuracyM": -3},
        {"lat": 31.2, "lon": 34.8, "accuracyM": 5001},
        {"lat": 31.2, "lon": 34.8, "accuracyM": 5, "street": "x"},
        {"lon": 34.8, "accuracyM": 5},
        [31.2, 34.8, 5],
        "31.2,34.8",
    ],
)
def test_bad_coordinates_are_refused(desk, place):  # noqa: F811
    status, answer = call("POST", "/api/v1/cases", body(place=place), email=HELPER)
    assert status == 400, answer
    # The error never repeats what was sent, and nothing was stored.
    assert "31.2" not in json.dumps(answer) and "34.8" not in json.dumps(answer)
    assert desk["social"].get_item(Key={"PK": f"CASE#{CASE}", "SK": "META"}).get("Item") is None


def test_infinity_and_nan_are_refused(desk):  # noqa: F811
    # json.loads accepts them; the API must not.
    for bad in (float("inf"), float("nan")):
        for axis in ("lat", "lon", "accuracyM"):
            place = {**PLACE, axis: bad}
            status, _ = call("POST", "/api/v1/cases", body(place=place), email=HELPER)
            assert status == 400, axis


def test_the_place_is_in_no_log_line(desk, caplog):  # noqa: F811
    # INFO: the level the Lambdas log at (below it, boto's own debug lines
    # print every request, which no Lambda turns on).
    caplog.set_level(logging.INFO)
    open_case(place=PLACE)
    call("POST", "/api/v1/cases", body(place={**PLACE, "lat": 91.2625371}), email=THIRD)
    read()
    read(who=FOURTH)
    listed()
    call("PUT", f"/api/v1/cases/{CASE}/going", email=FOURTH)
    move("closed", "treated")
    read()
    logged = caplog.text
    for digits in ("31.26", "34.80", "2625371", "8019994", "31.263", "34.802"):
        assert digits not in logged
    assert CASE in logged  # the lines are there; only the place is not


def test_a_member_with_no_mark_never_sees_it(desk):  # noqa: F811
    open_case(place=PLACE)
    for who in (THIRD, FOURTH):
        status, answer = read(who=who)
        assert status == 200, answer
        assert not place_in(answer)
