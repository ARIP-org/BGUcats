"""People (B5): a person's page and their posts; and, since the owner
removed friends on 2026-12-02, that nothing of them is left: no invite
code, no friends' routes, no friend's mark on a post, a post's area its
author's alone, and no name vote in anyone's feed.
"""

import pytest

from app import handler
from common import polls

from .test_me import ADMIN, HELPER, aws, call  # noqa: F401  (the fixture)
from .test_posts import CAT, POST, campus, make_post, published  # noqa: F401

THIRD = "third@example.com"
PEOPLE = (ADMIN, HELPER, THIRD)
PERSON_KEYS = {"userId", "username", "displayName", "avatar", "since", "me", "found"}


@pytest.fixture
def people(campus):  # noqa: F811
    campus["data"].put_item(
        Item={"PK": f"ADMIN#{THIRD}", "SK": "META", "email": THIRD, "role": "user"}
    )
    call("POST", "/api/v1/me/terms", {"version": "2026-11"}, email=THIRD)
    campus["me"] = {who: call("GET", "/api/v1/me", email=who)[1] for who in PEOPLE}
    return campus


def counted(people, who, sk, cats_met):
    people["social"].put_item(
        Item={
            "PK": f"USER#{people['me'][who]['userId']}",
            "SK": sk,
            "catsMet": cats_met,
            "encounters": cats_met,
        }
    )


def met(people, who, cat, last_day):
    people["social"].put_item(
        Item={
            "PK": f"USER#{people['me'][who]['userId']}",
            "SK": f"MET#{cat}",
            "catId": cat,
            "lastDay": last_day,
            "firstDay": last_day,
            "days": 1,
            "encounters": 1,
        }
    )


def suggest(name, email, cat=CAT):
    status, body = call("POST", f"/api/v1/cats/{cat}/names", {"name": name}, email=email)
    assert status == 200, body
    return body


def vote(key, email, cat=CAT):
    status, body = call("PUT", f"/api/v1/cats/{cat}/vote", {"nameKey": key}, email=email)
    assert status == 200, body
    return body


def feed(who, cursor=None):
    status, body = call(
        "GET", "/api/v1/feed", email=who, query={"cursor": cursor} if cursor else None
    )
    assert status == 200, body
    return body


def kinds(body):
    return [c.get("type", "post") for c in body["cards"]]


def test_a_persons_page_and_their_posts(people):
    make_post()
    helper = people["me"][HELPER]["userId"]
    counted(people, HELPER, "STATS#ALL", 7)
    for cat, day in (("c1", "2026-11-01"), ("c2", "2026-11-09"), ("c3", "2026-11-04"), ("c4", "2026-10-30")):
        met(people, HELPER, cat, day)
    status, body = call("GET", f"/api/v1/users/{helper}", email=ADMIN)
    assert status == 200
    theirs = body["person"]
    assert set(theirs) == PERSON_KEYS | {"cats"}
    # The three cats they met last, newest first.
    assert (theirs["username"], theirs["found"], theirs["me"], theirs["cats"]) == (
        people["me"][HELPER]["username"],
        7,
        False,
        ["c2", "c3", "c1"],
    )
    assert HELPER not in str(body)  # never their email

    # A post still being checked is its author's alone.
    assert call("GET", f"/api/v1/users/{helper}/posts", email=ADMIN)[1]["cards"] == []
    published(people["social"], POST)
    cards = call("GET", f"/api/v1/users/{helper}/posts", email=ADMIN)[1]["cards"]
    assert [c["postId"] for c in cards] == [POST]
    assert "state" not in cards[0]

    # Yourself, and nobody.
    mine = call("GET", f"/api/v1/users/{helper}", email=HELPER)[1]["person"]
    assert set(mine) == PERSON_KEYS | {"cats"} and mine["me"] is True
    for path in ("/api/v1/users/01JD0000000000000000000XXX", "/api/v1/users/01JD0000000000000000000XXX/posts"):
        status, body = call("GET", path, email=ADMIN)
        assert (status, body["code"]) == (404, "gone")


# ------------------------------------------------- what is left of friends


def test_an_account_is_made_with_no_invite_code(people):
    for who in PEOPLE:
        assert "inviteCode" not in people["me"][who]
    items = people["social"].scan()["Items"]
    assert not [i for i in items if i["PK"].startswith("INVITE#") or "inviteCode" in i]


@pytest.mark.parametrize(
    ("method", "path"),
    [
        ("GET", "/api/v1/me/invite"),
        ("POST", "/api/v1/invites/abcdefghjk/accept"),
        ("GET", "/api/v1/friends"),
        ("DELETE", "/api/v1/friends/01JD0000000000000000000XXX"),
    ],
)
def test_the_friends_routes_are_gone(people, method, path):
    status, body = call(method, path, email=HELPER)
    assert status == 404, body
    assert not [i for i in people["social"].scan()["Items"] if i["SK"].startswith("FRIEND#")]


def test_a_post_names_no_friend_and_its_area_is_its_authors_alone(people):
    make_post()  # HELPER's, at the library
    published(people["social"], POST)
    helper = people["me"][HELPER]["userId"]
    # A friendship left from before 2026-12-02 changes nothing either.
    admin = people["me"][ADMIN]["userId"]
    for a, b in ((admin, helper), (helper, admin)):
        people["social"].put_item(
            Item={"PK": f"USER#{a}", "SK": f"FRIEND#{b}", "userId": a, "friendId": b, "since": "2026-11-20T00:00:00Z", "via": "invite"}
        )

    def cards(who):
        return [
            feed(who)["cards"][0],
            call("GET", f"/api/v1/posts/{POST}", email=who)[1]["post"],
            call("GET", f"/api/v1/cats/{CAT}/posts", email=who)[1]["cards"][0],
            call("GET", f"/api/v1/users/{helper}/posts", email=who)[1]["cards"][0],
        ]

    for card in cards(HELPER):
        assert card["region"] == "library"
    for who in (ADMIN, THIRD):
        for card in cards(who):
            assert card["region"] is None
            assert set(card["author"]) == {"userId", "username", "displayName", "avatar"}
    assert set(call("GET", f"/api/v1/users/{helper}", email=ADMIN)[1]["person"]) == PERSON_KEYS | {"cats"}


def test_a_name_vote_is_in_nobodys_feed(people):
    from tests.events.stream import Stream

    stream = Stream(people["social"])
    suggest("Mango", HELPER)
    stream.settle()
    vote("mango", THIRD)
    stream.settle()
    for who in PEOPLE:
        assert feed(who)["cards"] == []
    # A vote is no longer written to the feed's index at all.
    votes = [i for i in people["social"].scan()["Items"] if i["SK"].startswith("VOTE#")]
    assert len(votes) == 2 and not [v for v in votes if "GSI2PK" in v or "GSI2SK" in v]


def test_a_vote_left_in_the_feeds_index_is_passed_over(people, monkeypatch):
    """A vote cast before 2026-12-02 keeps the feed's keys it was written
    with, until it is moved or taken back. The feed reads past it: the
    posts around it make the page, and the next page goes on after it."""
    make_post()
    published(people["social"], POST)
    post = people["social"].get_item(Key={"PK": f"POST#{POST}", "SK": "META"})["Item"]
    month, at = post["GSI2PK"], post["GSI2SK"].split("#", 1)[0]
    third = people["me"][THIRD]["userId"]
    people["social"].put_item(
        Item={
            **polls.vote_key(CAT, third),
            "catId": CAT,
            "userId": third,
            "nameKey": "simba",
            "at": at,
            "GSI2PK": month,
            "GSI2SK": f"{at}~#V#{CAT}#{third}",  # just after the post
        }
    )
    for who in PEOPLE:
        assert kinds(feed(who)) == ["post"]
    # A page of one: the old vote is not a card, and the post still is.
    monkeypatch.setattr(handler, "FEED_PAGE", 1)
    first = feed(ADMIN)
    assert [c["postId"] for c in first["cards"]] == [POST]
    assert feed(ADMIN, first["cursor"])["cards"] == []
