"""The global top (the owner's word of 2026-12-02): every member with
points, most first, read with one Query of GSI2 (`TOP#ALL`), whose keys
the events Lambda keeps on each person's `STATS#ALL` item.

Runs the desk's API, the member API and the events Lambda together.
"""

import pytest

import place_on_top
import recount
from app import handler
from events import handler as events

from .test_encounters import (  # noqa: F401  (the fixture)
    SIMBA,
    campus,
    desk_call,
    encounter,
    pick,
    post,
)
from .test_me import ADMIN, HELPER, aws, call  # noqa: F401  (the fixture)
from .test_wipe_staging_posts import STAGING, Session

THIRD = "third@example.com"
FOURTH = "fourth@example.com"
ROW = {"userId", "username", "displayName", "avatar", "points", "rank", "me"}


@pytest.fixture
def members(campus):  # noqa: F811
    """Four members: the campus's two and two more, none with points."""
    for who in (THIRD, FOURTH):
        campus["data"].put_item(
            Item={"PK": f"ADMIN#{who}", "SK": "META", "email": who, "role": "user"}
        )
    campus["me"] = {
        who: call("GET", "/api/v1/me", email=who)[1] for who in (ADMIN, HELPER, THIRD, FOURTH)
    }
    campus["stream"].settle()
    return campus


def uid(world, who):
    return world["me"][who]["userId"]


def give(world, who, points, fed=0):
    """`who`'s counters as the events Lambda leaves them, and their place."""
    world["social"].update_item(
        Key={"PK": f"USER#{uid(world, who)}", "SK": "STATS#ALL"},
        UpdateExpression="SET points = :p, fedPoints = :f",
        ExpressionAttributeValues={":p": points, ":f": fed},
    )
    events.place_on_top(f"USER#{uid(world, who)}")


def top(email=HELPER):
    status, body = call("GET", "/api/v1/top", email=email)
    assert status == 200, body
    return body


def ranks(body):
    return [(row["username"], row["points"], row["rank"]) for row in body["people"]]


def name(world, who):
    return world["me"][who]["username"]


def stats(world, who):
    return world["social"].get_item(
        Key={"PK": f"USER#{uid(world, who)}", "SK": "STATS#ALL"}
    ).get("Item")


def test_nobody_with_points_is_an_empty_top_and_no_rank(members):
    body = top()
    assert body["people"] == []
    assert set(body["me"]) == ROW
    assert (body["me"]["userId"], body["me"]["points"], body["me"]["rank"], body["me"]["me"]) == (
        uid(members, HELPER),
        0,
        None,
        True,
    )


def test_points_earned_put_a_person_on_the_top(members):
    encounter(members)
    pick(SIMBA)
    assert post(members)[0] == 200
    members["stream"].settle()
    # The events Lambda wrote the index's keys beside the points.
    item = stats(members, HELPER)
    assert (item["GSI2PK"], item["GSI2SK"]) == ("TOP#ALL", f"{5:010d}#{uid(members, HELPER)}")
    body = top(ADMIN)
    assert ranks(body) == [(name(members, HELPER), 5, 1)]
    assert all(set(row) == ROW for row in body["people"])
    assert body["people"][0]["me"] is False
    # Never an email, anyone's.
    assert HELPER not in str(body) and ADMIN not in str(body)
    # The admin has no points: their own row, no rank.
    assert (body["me"]["userId"], body["me"]["points"], body["me"]["rank"]) == (
        uid(members, ADMIN),
        0,
        None,
    )
    # The helper's own answer: theirs is the row on the top.
    mine = top(HELPER)
    assert mine["me"] == {**mine["people"][0], "me": True}
    assert mine["people"][0]["me"] is True
    # The recount agrees with what the Lambda wrote.
    assert recount.differences(recount.read(members["social"])) == []


def test_most_points_first_and_the_same_points_share_a_place(members):
    give(members, THIRD, 30)
    give(members, HELPER, 15, fed=5)
    give(members, FOURTH, 20)
    give(members, ADMIN, 10)
    body = top(ADMIN)
    assert [row[1:] for row in ranks(body)] == [(30, 1), (20, 2), (20, 2), (10, 4)]
    assert ranks(body)[0][0] == name(members, THIRD)
    assert {ranks(body)[1][0], ranks(body)[2][0]} == {name(members, HELPER), name(members, FOURTH)}
    # Feedings count with encounters, as on the achievements card.
    assert next(r for r in body["people"] if r["userId"] == uid(members, HELPER))["points"] == 20
    assert body["me"] == {**body["people"][3], "me": True}


def test_no_points_is_off_the_top(members):
    give(members, THIRD, 30)
    give(members, THIRD, 0)
    assert "GSI2PK" not in stats(members, THIRD)
    assert top()["people"] == []


def test_a_block_leaves_either_out_and_the_places_close_up(members):
    give(members, THIRD, 30)
    give(members, FOURTH, 20)
    give(members, HELPER, 10)
    status, _ = call("PUT", f"/api/v1/blocks/{uid(members, THIRD)}", email=HELPER)
    assert status == 200
    # Neither sees the other, and no gap says someone was left out.
    assert ranks(top(HELPER)) == [(name(members, FOURTH), 20, 1), (name(members, HELPER), 10, 2)]
    assert ranks(top(THIRD)) == [(name(members, THIRD), 30, 1), (name(members, FOURTH), 20, 2)]
    # Everyone else sees all three.
    assert [r[0] for r in ranks(top(ADMIN))] == [name(members, w) for w in (THIRD, FOURTH, HELPER)]


def test_the_callers_place_beyond_the_top_is_counted(members, monkeypatch):
    give(members, THIRD, 30)
    give(members, FOURTH, 20)
    give(members, ADMIN, 15)
    give(members, HELPER, 10)
    monkeypatch.setattr(handler, "TOP_SIZE", 1)
    monkeypatch.setattr(handler, "TOP_READ", 1)
    body = top(HELPER)
    assert ranks(body) == [(name(members, THIRD), 30, 1)]
    assert (body["me"]["points"], body["me"]["rank"], body["me"]["me"]) == (10, 4, True)
    # Someone the caller blocked is not counted above them either.
    assert call("PUT", f"/api/v1/blocks/{uid(members, FOURTH)}", email=HELPER)[0] == 200
    assert top(HELPER)["me"]["rank"] == 3
    # Points not on the top yet (counted before it existed): still a place.
    members["social"].update_item(
        Key={"PK": f"USER#{uid(members, HELPER)}", "SK": "STATS#ALL"},
        UpdateExpression="SET points = :p REMOVE GSI2PK, GSI2SK",
        ExpressionAttributeValues={":p": 16},
    )
    assert (top(HELPER)["me"]["points"], top(HELPER)["me"]["rank"]) == (16, 2)


def test_a_ban_takes_a_person_off_the_top_until_it_is_lifted(members):
    give(members, THIRD, 30)
    give(members, HELPER, 10)
    assert desk_call("POST", f"/api/people/{uid(members, THIRD)}/ban")[0] == 200
    members["stream"].settle()
    assert "GSI2PK" not in stats(members, THIRD)
    assert ranks(top()) == [(name(members, HELPER), 10, 1)]
    # Their points stay: lifting the ban puts them back where they were.
    assert desk_call("POST", f"/api/people/{uid(members, THIRD)}/unban")[0] == 200
    members["stream"].settle()
    assert ranks(top()) == [(name(members, THIRD), 30, 1), (name(members, HELPER), 10, 2)]


def test_an_account_going_away_is_left_out_at_once(members):
    give(members, THIRD, 30)
    give(members, HELPER, 10)
    members["social"].update_item(
        Key={"PK": f"USER#{uid(members, THIRD)}", "SK": "PROFILE"},
        UpdateExpression="SET #s = :deleting",
        ExpressionAttributeNames={"#s": "status"},
        ExpressionAttributeValues={":deleting": "deleting"},
    )
    assert ranks(top()) == [(name(members, HELPER), 10, 1)]


def test_the_own_row_shows_the_name_and_photo_its_owner_sees(members):
    give(members, HELPER, 10)
    assert call("PATCH", "/api/v1/me", {"displayName": "New Name"}, email=HELPER)[0] == 200
    assert top(HELPER)["people"][0]["displayName"] == "New Name"
    # Everyone else sees the published one until it has been checked.
    assert top(ADMIN)["people"][0]["displayName"] == members["me"][HELPER]["displayName"]


def test_a_write_whose_points_moved_meanwhile_is_left_to_the_next(members):
    give(members, HELPER, 10)
    read = stats(members, HELPER)
    give(members, HELPER, 12)
    want = events.top_key(uid(members, HELPER), 10)
    assert events.write_top(members["social"], read, want) is False
    assert stats(members, HELPER)["GSI2SK"] == events.top_key(uid(members, HELPER), 12)
    # A deleted account's item is never made again by it.
    members["social"].delete_item(Key={"PK": f"USER#{uid(members, HELPER)}", "SK": "STATS#ALL"})
    assert events.write_top(members["social"], read, want) is False
    assert stats(members, HELPER) is None


def test_the_recount_names_a_place_that_is_wrong(members):
    give(members, HELPER, 10)
    members["social"].update_item(
        Key={"PK": f"USER#{uid(members, HELPER)}", "SK": "STATS#ALL"},
        UpdateExpression="REMOVE GSI2PK, GSI2SK",
    )
    user = f"USER#{uid(members, HELPER)}"
    want = events.top_key(uid(members, HELPER), 10)
    assert f"{user} STATS#ALL top: stored None, counted {want}" in recount.differences(
        recount.read(members["social"])
    )


def test_the_backfill_puts_everyone_in_place_once_and_only_in_staging(members):
    give(members, THIRD, 30)
    give(members, HELPER, 10)
    for who in (THIRD, HELPER):
        members["social"].update_item(
            Key={"PK": f"USER#{uid(members, who)}", "SK": "STATS#ALL"},
            UpdateExpression="REMOVE GSI2PK, GSI2SK",
        )
    assert top()["people"] == []

    def run(*args, account=STAGING, profile="bgucats-staging-admin"):
        said = []
        found = place_on_top.main(
            [*args, "--table", members["social"].name],
            environ={"AWS_PROFILE": profile},
            make_session=lambda **kw: Session(account, []),
            say=said.append,
        )
        return found, said

    # Without --yes: counted, nothing written.
    found, said = run()
    assert len(found) == 2 and "Nothing written" in said[-1]
    assert top()["people"] == []
    found, said = run("--yes")
    assert said[-1] == "Written: 2."
    assert ranks(top()) == [(name(members, THIRD), 30, 1), (name(members, HELPER), 10, 2)]
    # Twice is once.
    assert run("--yes")[0] == []
    # Never another account.
    with pytest.raises(SystemExit):
        run("--yes", profile="bgucats-prod-admin")
    with pytest.raises(SystemExit):
        run("--yes", account="395591097129")
