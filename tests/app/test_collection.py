"""`GET /me/cats`: the cats a member met, for the app's collection.

The caller's `MET#` items (B3b), which the events Lambda keeps from their
encounters: the label, else their own pick; nothing for a rejected one.
Runs the desk's API, the member API and the events Lambda together, as
tests/app/test_encounters.py does, with tests/events/stream.py standing in
for the table's stream.
"""

from app import handler
from tests.app.test_me import call

from .test_encounters import (  # noqa: F401  (the fixture)
    BAMBA,
    SECOND,
    SECOND_PHOTO,
    SESSION,
    SIMBA,
    campus,
    desk_call,
    encounter,
    label,
    pick,
)
from .test_me import ADMIN, HELPER, aws  # noqa: F401  (the fixture)

GONE = "01JD0000000000000000000CA9"
KEYS = {"catId", "encounters", "days", "firstDay", "lastDay"}


def collection(email=HELPER):
    status, body = call("GET", "/api/v1/me/cats", email=email)
    assert status == 200
    return body["cats"]


def met(campus, cat, first, last, encounters=1, days=1, user=None):  # noqa: F811
    """A `MET#` item as the events Lambda writes it."""
    campus["social"].put_item(
        Item={
            "PK": f"USER#{user or campus['user']}",
            "SK": f"MET#{cat}",
            "catId": cat,
            "firstDay": first,
            "lastDay": last,
            "days": days,
            "encounters": encounters,
        }
    )


def test_the_route_is_a_members_own_like_their_posts():
    routes = {(method, path): role for method, path, _, role in handler.ROUTES}
    assert routes[("GET", r"^/api/v1/me/cats$")] == "user"
    assert routes[("GET", r"^/api/v1/me/posts$")] == "user"


def test_nobody_met_yet_is_an_empty_collection(campus):  # noqa: F811
    assert collection() == []


def test_a_pick_fills_its_cats_slot_with_its_numbers(campus):  # noqa: F811
    encounter(campus)
    pick(SIMBA)
    campus["stream"].settle()
    [simba] = collection()
    assert set(simba) == KEYS
    assert simba["catId"] == SIMBA
    assert (simba["encounters"], simba["days"]) == (1, 1)
    assert simba["firstDay"] == simba["lastDay"]
    # The same numbers as the cat's page.
    page = call("GET", f"/api/v1/cats/{SIMBA}", email=HELPER)[1]["cat"]["met"]
    assert {k: simba[k] for k in KEYS - {"catId"}} == page


def test_a_label_that_disagrees_moves_the_cat(campus):  # noqa: F811
    encounter(campus)
    pick(SIMBA)
    campus["stream"].settle()
    label(BAMBA)
    campus["stream"].settle()
    assert [c["catId"] for c in collection()] == [BAMBA]


def test_a_rejected_encounter_takes_its_cat_back(campus):  # noqa: F811
    encounter(campus)
    pick(SIMBA)
    campus["stream"].settle()
    assert desk_call("POST", f"/api/sessions/{SESSION}/reject")[0] == 200
    campus["stream"].settle()
    assert collection() == []


def test_two_encounters_with_one_cat_are_one_slot(campus):  # noqa: F811
    encounter(campus)
    pick(SIMBA)
    encounter(campus, SECOND, SECOND_PHOTO)
    pick(SIMBA, SECOND)
    campus["stream"].settle()
    [simba] = collection()
    assert (simba["encounters"], simba["days"]) == (2, 1)


def test_the_cat_met_last_comes_first(campus):  # noqa: F811
    met(campus, SIMBA, "2026-10-01", "2026-11-20", encounters=4, days=3)
    met(campus, BAMBA, "2026-11-01", "2026-11-28")
    assert [c["catId"] for c in collection()] == [BAMBA, SIMBA]
    assert collection()[1] == {
        "catId": SIMBA,
        "encounters": 4,
        "days": 3,
        "firstDay": "2026-10-01",
        "lastDay": "2026-11-20",
    }


def test_a_cat_that_is_gone_is_left_out(campus):  # noqa: F811
    # Deleted, or merged into another: its `MET#` goes a moment later.
    met(campus, SIMBA, "2026-11-01", "2026-11-01")
    met(campus, GONE, "2026-11-02", "2026-11-02")
    assert [c["catId"] for c in collection()] == [SIMBA]
    listed = {c["catId"] for c in call("GET", "/api/v1/cats", email=HELPER)[1]["cats"]}
    assert {c["catId"] for c in collection()} <= listed


def test_only_the_callers_own_cats(campus):  # noqa: F811
    other = call("GET", "/api/v1/me", email=ADMIN)[1]["userId"]
    met(campus, BAMBA, "2026-11-01", "2026-11-01", user=other)
    met(campus, SIMBA, "2026-11-02", "2026-11-02")
    assert [c["catId"] for c in collection()] == [SIMBA]
    assert [c["catId"] for c in collection(ADMIN)] == [BAMBA]


def test_it_reads_no_cats_photos(campus, monkeypatch):  # noqa: F811
    # Names and covers are GET /cats', which the phone holds: nothing here
    # reads a cat's photos or signs one.
    def refuse(*_, **__):
        raise AssertionError("the collection read a cat's photos")

    monkeypatch.setattr(handler, "_photos_of", refuse)
    met(campus, SIMBA, "2026-11-01", "2026-11-01")
    assert [c["catId"] for c in collection()] == [SIMBA]
