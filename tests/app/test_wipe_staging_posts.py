"""scripts/wipe_staging_posts.py: every post in staging goes, with its likes,
the reports of it and the counters it set; nothing else, and never in an
account that is not staging's.

Runs the desk's API, the member API and the events Lambda together on
moto (tests/app/test_encounters.py), the way a campus is made; the script
is then pointed at the same table, through a session that answers as the
staging account would.
"""

import boto3
import pytest

import recount
import wipe_staging_posts as wipe
from tests.app.test_encounters import (  # noqa: F401  (the fixture)
    BAMBA,
    POST,
    SECOND,
    SECOND_PHOTO,
    SESSION,
    SIMBA,
    campus,
    desk_call,
    enc,
    encounter,
    met,
    pick,
    post,
)
from tests.app.test_me import ADMIN, HELPER, aws, call  # noqa: F401  (the fixture)

STAGING = "586943192664"
PROPOSAL = "01JD0000000000000000000PR1"
HELD_POST = "01JD0000000000000000000PS2"
REPORT = "01JD0000000000000000000RP1"


class Session:
    """A boto3 session as `aws sso login` leaves one, on moto: its STS
    answers with `account`; DynamoDB is moto's."""

    def __init__(self, account, made):
        self.account = account
        made.append(self)
        self.asked_for_tables = False

    def client(self, name):
        assert name == "sts"
        account = self.account

        class Sts:
            def get_caller_identity(self):
                return {"Account": account}

        return Sts()

    def resource(self, name):
        self.asked_for_tables = True
        return boto3.resource(name, region_name="us-east-1")


def run(world, *args, account=STAGING, profile="bgucats-staging-admin", made=None):
    made = [] if made is None else made
    said = []
    found = wipe.main(
        [*args, "--table", world["social"].name],
        environ={"AWS_PROFILE": profile},
        make_session=lambda **kw: Session(account, made),
        say=said.append,
    )
    return found, said, made


def everything(table):
    return {(i["PK"], i["SK"]): i for i in recount.read(table)}


def stats(world):
    item = world["social"].get_item(
        Key={"PK": f"USER#{world['user']}", "SK": "STATS#ALL"}
    )["Item"]
    return {k: int(item.get(k, 0)) for k in ("encounters", "catsMet", "posts", "points")}


def public(world, cat):
    return world["social"].get_item(Key={"PK": f"CAT#{cat}", "SK": "PUBLIC"}).get(
        "Item", {}
    )


@pytest.fixture
def posted(campus):  # noqa: F811
    """A campus with posts in every state that matters: one published on
    Simba, liked by the admin and reported by them, and one held for a new
    cat; and the counters the events Lambda keeps from them."""
    encounter(campus)
    pick(SIMBA)
    assert post(campus)[0] == 200
    encounter(campus, SECOND, SECOND_PHOTO)
    status, _ = call(
        "POST",
        "/api/v1/proposals",
        {"proposalId": PROPOSAL, "sessionId": SECOND, "nameIdea": "Hummus"},
        email=HELPER,
    )
    assert status == 200
    status, _ = call(
        "POST",
        "/api/v1/posts",
        {
            "postId": HELD_POST,
            "sessionId": SECOND,
            "photoIds": [SECOND_PHOTO],
            "claim": {"proposalId": PROPOSAL},
        },
        email=HELPER,
    )
    assert status == 200
    campus["stream"].settle()
    assert call("PUT", f"/api/v1/posts/{POST}/like", email=ADMIN)[0] == 200
    status, _ = call(
        "POST",
        "/api/v1/reports",
        {"reportId": REPORT, "targetType": "post", "targetId": POST, "reason": "spam"},
        email=ADMIN,
    )
    assert status == 200
    campus["stream"].settle()
    # As the app has them before the wipe.
    simba = public(campus, SIMBA)
    assert (int(simba["posts"]), int(simba["likes"])) == (1, 1) and simba["lastSeenAt"]
    assert stats(campus) == {"encounters": 2, "catsMet": 1, "posts": 2, "points": 5}
    assert recount.differences(recount.read(campus["social"])) == []
    assert [r["target"]["postId"] for r in desk_reports()] == [POST]
    return campus


def desk_reports():
    status, body = desk_call("GET", "/api/reports")
    assert status == 200
    return [r for r in body["reports"] if r["target"]["type"] == "post"]


def test_a_dry_run_counts_and_changes_nothing(posted):
    before = everything(posted["social"])
    found, said, _ = run(posted)
    assert everything(posted["social"]) == before
    assert len(found["posts"]) == 2 and len(found["likes"]) == 1
    assert len(found["reports"]) == 1 and len(found["reported"]) == 1
    assert [r["PK"].split("#")[2] for r in found["rates"]] == ["posts"]
    assert len(found["encounters"]) == 2
    assert [c["PK"] for c in found["cats"]] == [f"CAT#{SIMBA}"]
    text = "\n".join(said)
    assert "Posts: 2 (pending 1, visible 1), with 1 likes." in text
    assert "Nothing deleted. Run again with --yes" in text


def test_with_yes_every_post_and_what_is_its_own_goes(posted):
    data_before = everything(posted["data"])
    proposal_before = posted["social"].get_item(
        Key={"PK": f"PROPOSAL#{PROPOSAL}", "SK": "META"}
    )["Item"]
    run(posted, "--yes")
    posted["stream"].settle()  # the events Lambda hears the encounters change

    left = everything(posted["social"])
    for pk, sk in left:
        assert not pk.startswith(("POST#", "REPORTED#post#", "MOD#POSTTEXT#")), (pk, sk)
        assert not (pk.startswith("RATE#") and "#posts#" in pk), pk
        assert not (pk.startswith("REPORT#") and left[(pk, sk)].get("targetType") == "post")
    # The cat's counters a post sets are back to nothing.
    simba = public(posted, SIMBA)
    assert (int(simba["posts"]), int(simba["likes"])) == (0, 0)
    assert "lastSeenAt" not in simba
    # The encounters stay, and still count; the points of a posted day go.
    assert "postId" not in enc(posted) and "postId" not in enc(posted, SECOND)
    assert set(met(posted)) == {SIMBA}
    assert stats(posted) == {"encounters": 2, "catsMet": 1, "posts": 0, "points": 0}
    # Every counter is what its items add up to, popularity included.
    assert recount.differences(recount.read(posted["social"])) == []
    # The proposal and the dataset are as they were.
    assert (
        posted["social"].get_item(Key={"PK": f"PROPOSAL#{PROPOSAL}", "SK": "META"})["Item"]
        == proposal_before
    )
    assert everything(posted["data"]) == data_before
    # What the app shows: no post anywhere, and the cat with none.
    for path, who in (
        ("/api/v1/me/posts", HELPER),
        ("/api/v1/feed", ADMIN),
        (f"/api/v1/cats/{SIMBA}/posts", ADMIN),
    ):
        assert call("GET", path, email=who)[1]["cards"] == [], path
    cat = call("GET", f"/api/v1/cats/{SIMBA}", email=HELPER)[1]["cat"]
    assert (cat["posts"], cat["likes"], cat["lastSeenAt"]) == (0, 0, None)
    assert desk_reports() == []
    # And the encounter may be posted again, as after an author's delete.
    assert post(posted, post_id="01JD0000000000000000000PS3")[0] == 200


def test_running_it_again_finds_nothing(posted):
    run(posted, "--yes")
    posted["stream"].settle()
    found, said, _ = run(posted)
    assert not any(found.values())
    assert "Posts: 0, with 0 likes." in "\n".join(said)


@pytest.mark.parametrize(
    "profile",
    ["bgucats-prod-admin", "bgucats-prod-ro", "mgmt-admin", "mgmt-ro", "", "default"],
)
def test_only_a_staging_profile_is_taken(posted, profile):
    before, made = everything(posted["social"]), []
    with pytest.raises(SystemExit) as stopped:
        run(posted, "--yes", profile=profile, made=made)
    assert "Nothing done" in str(stopped.value)
    # Refused by its name, before any call to AWS.
    assert made == []
    assert everything(posted["social"]) == before


def test_another_account_is_refused_before_the_table_is_read(posted):
    before = everything(posted["social"])
    for account in ("395591097129", "851725214678", "123456789012"):
        made = []
        with pytest.raises(SystemExit) as stopped:
            run(posted, "--yes", account=account, made=made)
        assert f"account {account}, but staging is {STAGING}" in str(stopped.value)
        assert [m.asked_for_tables for m in made] == [False]
    assert everything(posted["social"]) == before


def test_keys_win_over_a_profile_so_they_are_refused():
    made = []
    with pytest.raises(SystemExit):
        wipe.staging_session(
            {"AWS_PROFILE": "bgucats-staging-admin", "AWS_ACCESS_KEY_ID": "AKIA..."},
            lambda **kw: Session(STAGING, made),
        )
    assert made == []


def test_the_staging_account_is_the_one_staging_hcl_names():
    assert wipe.staging_account() == STAGING


def test_the_plan_names_only_what_is_a_posts():
    items = [
        {"PK": "POST#P1", "SK": "META", "status": "visible"},
        {"PK": "POST#P1", "SK": "LIKE#u1"},
        {"PK": "REPORT#R1", "SK": "META", "targetType": "post"},
        {"PK": "REPORT#R2", "SK": "META", "targetType": "user"},
        {"PK": "REPORTED#post#P1", "SK": "BY#u2"},
        {"PK": "REPORTED#user#u3", "SK": "BY#u2"},
        {"PK": "MOD#POSTTEXT#P1", "SK": "RUN#2026-12-02T00:00:00Z"},
        {"PK": "RATE#u1#posts#1800000000", "SK": "META"},
        {"PK": "RATE#u1#likes#1800000000", "SK": "META"},
        {"PK": "CAT#C1", "SK": "PUBLIC", "posts": 1, "likes": 0},
        {"PK": "CAT#C2", "SK": "PUBLIC", "pop2026-12": 3},
        {"PK": "CAT#C1", "SK": "VOTE#u1"},
        {"PK": "USER#u1", "SK": "ENC#S1", "postId": "P1"},
        {"PK": "USER#u1", "SK": "ENC#S2"},
        {"PK": "PROPOSAL#X", "SK": "META"},
    ]
    found = wipe.plan(items)
    named = {kind: [(i["PK"], i["SK"]) for i in found[kind]] for kind in found}
    assert named == {
        "posts": [("POST#P1", "META")],
        "likes": [("POST#P1", "LIKE#u1")],
        "reports": [("REPORT#R1", "META")],
        "reported": [("REPORTED#post#P1", "BY#u2")],
        "moderation": [("MOD#POSTTEXT#P1", "RUN#2026-12-02T00:00:00Z")],
        "rates": [("RATE#u1#posts#1800000000", "META")],
        "cats": [("CAT#C1", "PUBLIC")],
        "encounters": [("USER#u1", "ENC#S1")],
    }
