"""Deleting an account (B10a): `DELETE /me` and the events Lambda's job
(docs/app-plan/03-data-model.md, "Deleting an account"; D14).

The milestone's own test: a seeded person who has done everything is
deleted; the social table then holds their user id nowhere, every counter
they touched is what a recount gives, and the job run again, a step at a
time, ends in the same tables.

Runs the member API, the desk's API and the events Lambda together, with
tests/events/stream.py standing in for the table's stream.
"""

import io
import json
import re
from decimal import Decimal
from pathlib import Path

import boto3
import pytest
from botocore.exceptions import ClientError
from PIL import Image

import recount
from app import handler
from events import handler as events

from .test_encounters import (  # noqa: F401  (the fixture)
    BAMBA,
    BUCKET,
    PHOTO,
    POST,
    SECOND,
    SECOND_PHOTO,
    SESSION,
    SIMBA,
    campus,
    desk_call,
    encounter,
    get,
    pick,
    post,
)
from .test_me import ADMIN, HELPER, aws, call  # noqa: F401  (the fixture)

THIRD = "third@example.com"
FOURTH = "fourth@example.com"
THIRD_SESSION = "01JD0000000000000000000SE3"
THIRD_PHOTO = "01JD0000000000000000000PH3"
ADMINS_POST = "01JD0000000000000000000PS2"
PROPOSAL = "01JD0000000000000000000PR1"
REPORT_BY = "01JD0000000000000000000RP1"
REPORT_OF = "01JD0000000000000000000RP2"
PHONE = "phone-0001"
CASE = "01JD0000000000000000000CS1"
ADMINS_CASE = "01JD0000000000000000000CS2"
MESSAGE = "01JD0000000000000000000MS1"
ADMINS_MESSAGE = "01JD0000000000000000000MS2"
RESPONDERS_MESSAGE = "01JD0000000000000000000MS3"


def jpeg():
    out = io.BytesIO()
    Image.new("RGB", (64, 64), "orange").save(out, "JPEG")
    return out.getvalue()


def scan(table):
    items, start = [], None
    while True:
        page = table.scan(**({"ExclusiveStartKey": start} if start else {}))
        items += page["Items"]
        start = page.get("LastEvaluatedKey")
        if not start:
            return items


def holding(table, needle):
    """(PK, SK, attribute) of every place `needle` appears in the table."""
    found = set()
    for item in scan(table):
        for name, value in item.items():
            if needle in str(value):
                found.add((item["PK"], item["SK"], name))
    return found


@pytest.fixture
def everything(campus, monkeypatch):  # noqa: F811
    """HELPER has done everything the app lets a person do."""
    monkeypatch.setattr(
        handler, "FLAGS", {"social": True, "gpa": True, "feeding": True, "cases": True}
    )
    # The events Lambda binds its tables at import, before moto (#135: it
    # now clears a deleted person's address from the dataset too).
    monkeypatch.setattr(events, "data_table", campus["data"])
    for who in (THIRD, FOURTH):
        campus["data"].put_item(
            Item={"PK": f"ADMIN#{who}", "SK": "META", "email": who, "role": "user"}
        )
        call("POST", "/api/v1/me/terms", {"version": "2026-11"}, email=who)
    me = {
        who: call("GET", "/api/v1/me", email=who)[1]
        for who in (ADMIN, HELPER, THIRD, FOURTH)
    }
    ids = {who: m["userId"] for who, m in me.items()}

    def ok(answer):
        status, body = answer
        assert status == 200, body
        return body

    # An encounter, picked and posted, and one the admin posted.
    encounter(campus)
    pick(SIMBA)
    ok(post(campus))
    encounter(campus, SECOND, SECOND_PHOTO, email=ADMIN)
    pick(BAMBA, SECOND, email=ADMIN)
    ok(
        call(
            "POST",
            "/api/v1/posts",
            {
                "postId": ADMINS_POST,
                "sessionId": SECOND,
                "photoIds": [SECOND_PHOTO],
                "claim": {"catId": BAMBA},
            },
            email=ADMIN,
        )
    )
    # A new cat proposed from a third encounter.
    encounter(campus, THIRD_SESSION, THIRD_PHOTO)
    ok(
        call(
            "POST",
            "/api/v1/proposals",
            {
                "proposalId": PROPOSAL,
                "sessionId": THIRD_SESSION,
                "nameIdea": "Hummus",
                "coat": "ginger",
                "regionId": "library",
                "traits": ["kitten"],
            },
            email=HELPER,
        )
    )
    campus["stream"].settle()
    # Likes both ways.
    ok(call("PUT", f"/api/v1/posts/{POST}/like", email=ADMIN))
    ok(call("PUT", f"/api/v1/posts/{ADMINS_POST}/like", email=HELPER))
    # A name suggested, which someone else voted for too, and a vote.
    ok(call("POST", f"/api/v1/cats/{SIMBA}/names", {"name": "Mango"}, email=HELPER))
    campus["stream"].settle()
    ok(call("PUT", f"/api/v1/cats/{SIMBA}/vote", {"nameKey": "mango"}, email=ADMIN))
    ok(call("PUT", f"/api/v1/cats/{BAMBA}/vote", {"nameKey": "bamba"}, email=HELPER))
    ok(call("PUT", f"/api/v1/cats/{BAMBA}/vote", {"nameKey": "bamba"}, email=THIRD))
    # A feeding.
    ok(
        call(
            "POST",
            f"/api/v1/cats/{SIMBA}/feedings",
            {"feedingId": "01JF" + "0" * 22},
            email=HELPER,
        )
    )
    # What an account made before friends were removed (2026-12-02) still
    # holds, though no route writes or reads it now: an invite code, and a
    # friendship with its mirror. They go with the person.
    campus["social"].update_item(
        Key={"PK": f"USER#{ids[HELPER]}", "SK": "PROFILE"},
        UpdateExpression="SET inviteCode = :code",
        ExpressionAttributeValues={":code": "oldcode234"},
    )
    campus["social"].put_item(
        Item={"PK": "INVITE#oldcode234", "SK": "META", "userId": ids[HELPER]}
    )
    for a, b in ((HELPER, ADMIN), (ADMIN, HELPER)):
        campus["social"].put_item(
            Item={
                "PK": f"USER#{ids[a]}",
                "SK": f"FRIEND#{ids[b]}",
                "userId": ids[a],
                "friendId": ids[b],
                "since": "2026-11-20T00:00:00Z",
                "via": "invite",
                "by": ids[HELPER],
            }
        )
    # A block each way.
    ok(call("PUT", f"/api/v1/blocks/{ids[THIRD]}", email=HELPER))
    ok(call("PUT", f"/api/v1/blocks/{ids[HELPER]}", email=FOURTH))
    # A report by them, and one about them.
    ok(
        call(
            "POST",
            "/api/v1/reports",
            {
                "reportId": REPORT_BY,
                "targetType": "post",
                "targetId": ADMINS_POST,
                "reason": "spam",
            },
            email=HELPER,
        )
    )
    ok(
        call(
            "POST",
            "/api/v1/reports",
            {
                "reportId": REPORT_OF,
                "targetType": "user",
                "targetId": ids[HELPER],
                "reason": "spam",
            },
            email=THIRD,
        )
    )
    # A case for the cat of the third encounter (H1): every member opens
    # one (H6), and a made-up number is set.
    ok(desk_call("PUT", "/api/cases/settings", {"number": "555 0100", "label": "Made up"}))
    ok(
        call(
            "POST",
            "/api/v1/cases",
            {
                "caseId": CASE,
                "sessionId": THIRD_SESSION,
                "photoIds": [THIRD_PHOTO],
                "kinds": ["limping"],
                "urgency": "today",
                "canStay": "back",
                # The exact place (CA3), made up.
                "place": {"lat": 31.2625371, "lon": 34.8019994, "accuracyM": 6.5},
            },
            email=HELPER,
        )
    )
    # On their case they wrote a message, and the admin answered and, by
    # reading it, saw it (H6).
    ok(
        call(
            "POST",
            f"/api/v1/cases/{CASE}/messages",
            {"messageId": MESSAGE, "text": "Still under the bench."},
            email=HELPER,
        )
    )
    ok(
        call(
            "POST",
            f"/api/v1/cases/{CASE}/messages",
            {"messageId": ADMINS_MESSAGE, "text": "On my way."},
            email=ADMIN,
        )
    )
    ok(call("GET", f"/api/v1/cases/{CASE}", email=ADMIN))
    # And on the admin's case they said "I'm going" and "The cat is OK",
    # and wrote on it.
    ok(
        call(
            "POST",
            "/api/v1/cases",
            {
                "caseId": ADMINS_CASE,
                "sessionId": SECOND,
                "photoIds": [SECOND_PHOTO],
                "kinds": ["thin"],
                "urgency": "wait",
                "canStay": "no",
            },
            email=ADMIN,
        )
    )
    ok(call("PUT", f"/api/v1/cases/{ADMINS_CASE}/going", email=HELPER))
    ok(call("PUT", f"/api/v1/cases/{ADMINS_CASE}/ok", email=HELPER))
    ok(
        call(
            "POST",
            f"/api/v1/cases/{ADMINS_CASE}/messages",
            {"messageId": RESPONDERS_MESSAGE, "text": "I can look this evening."},
            email=HELPER,
        )
    )
    # A phone, and a profile photo.
    ok(
        call(
            "PUT",
            f"/api/v1/me/devices/{PHONE}",
            {"apnsToken": "ab" * 32, "environment": "production"},
            email=HELPER,
        )
    )
    started = ok(call("POST", "/api/v1/me/avatar", email=HELPER))
    campus["s3"].put_object(
        Bucket=BUCKET,
        Key=started["upload"]["fields"]["key"],
        Body=jpeg(),
        ContentType="image/jpeg",
    )
    ok(call("POST", f"/api/v1/me/avatar/{started['avatarId']}/complete", email=HELPER))
    campus["stream"].settle()

    mine = {
        i["SK"].split("#")[0]
        for i in campus["social"].query(
            KeyConditionExpression="PK = :pk",
            ExpressionAttributeValues={":pk": f"USER#{ids[HELPER]}"},
        )["Items"]
    }
    # Everything this test claims was done, so a later change to the
    # routes cannot quietly make it test less.
    assert {
        "PROFILE",
        "ENC",
        "MET",
        "METM",
        "STATS",
        "BADGE",
        "FED",
        "FEDCAT",
        "FRIEND",
        "BLOCK",
        "BLOCKEDBY",
        "DEVICE",
    } <= mine
    assert get(campus["social"], f"USER#{ids[HELPER]}", "PROFILE")["avatarKey"]
    assert (
        get(campus["social"], f"CAT#{SIMBA}", "NAME#mango")["suggestedBy"]
        == ids[HELPER]
    )
    assert get(campus["social"], f"POST#{POST}", "META")["status"] == "visible"
    assert not recount.differences(scan(campus["social"]))
    campus["ids"] = ids
    return campus


def delete(email=HELPER, body=None):
    return call(
        "DELETE",
        "/api/v1/me",
        {"confirm": "delete"} if body is None else body,
        email=email,
    )


def avatars(world, user_id):
    listing = world["s3"].list_object_versions(
        Bucket=BUCKET, Prefix=f"avatars/{user_id}/"
    )
    return listing.get("Versions", []) + listing.get("DeleteMarkers", [])


def test_deleting_asks_to_be_sure(everything):
    status, body = delete(body={})
    assert (status, body["code"]) == (400, "confirm")
    status, body = delete(body={"confirm": "yes"})
    assert status == 400
    assert call("GET", "/api/v1/me", email=HELPER)[0] == 200


def test_after_deletion_nothing_in_the_app_names_the_person(everything):
    world, me = everything, everything["ids"][HELPER]
    assert avatars(world, me)
    status, body = delete()
    assert (status, body) == (200, {"deleting": True})
    # From now on every call by them, a second deletion too, is `gone`.
    for method, path in (
        ("GET", "/api/v1/me"),
        ("DELETE", "/api/v1/me"),
        ("GET", "/api/v1/feed"),
    ):
        status, body = call(method, path, {"confirm": "delete"}, email=HELPER)
        assert (status, body["code"]) == (403, "gone"), path
    # The photo is gone at once: only the member API may touch the bucket.
    assert avatars(world, me) == []

    world["stream"].settle()

    assert holding(world["social"], me) == set()
    assert holding(world["social"], HELPER) == set()
    assert recount.differences(scan(world["social"])) == []

    social = world["social"]
    # Their post is removed, with no author; the admin's like went with it.
    theirs = get(social, f"POST#{POST}", "META")
    assert (theirs["status"], theirs["hiddenReason"], int(theirs["likeCount"])) == (
        "removed",
        "deleted",
        0,
    )
    assert "GSI2PK" not in theirs and "GSI1PK" not in theirs
    assert get(social, f"POST#{POST}", f"LIKE#{world['ids'][ADMIN]}") is None
    # Their like on the admin's post is taken back, with the cat's count.
    admins = get(social, f"POST#{ADMINS_POST}", "META")
    assert int(admins["likeCount"]) == 0
    simba, bamba = (
        get(social, f"CAT#{SIMBA}", "PUBLIC"),
        get(social, f"CAT#{BAMBA}", "PUBLIC"),
    )
    assert (int(simba["posts"]), int(simba["likes"])) == (0, 0)
    assert (int(bamba["posts"]), int(bamba["likes"])) == (1, 0)
    # Their name stays, with no suggester and the admin's one vote; their
    # vote for Bamba's name is taken back.
    mango = get(social, f"CAT#{SIMBA}", "NAME#mango")
    assert (mango["status"], int(mango["votes"]), "suggestedBy" in mango) == (
        "live",
        1,
        False,
    )
    assert int(simba["voteTotal"]) == 1 and simba["leaderName"] == "Mango"
    assert int(get(social, f"CAT#{BAMBA}", "NAME#bamba")["votes"]) == 1
    assert int(bamba["voteTotal"]) == 1
    # Their feeding is gone, and so Simba was never fed.
    assert "lastFedAt" not in simba
    # The others keep their own side of nothing: no friend or block.
    for other in (ADMIN, THIRD, FOURTH):
        left = social.query(
            KeyConditionExpression="PK = :pk",
            ExpressionAttributeValues={":pk": f"USER#{world['ids'][other]}"},
        )["Items"]
        assert not [
            i
            for i in left
            if i["SK"].split("#")[0] in ("FRIEND", "BLOCK", "BLOCKEDBY")
        ]
    # Reports stay, with them cut out.
    by, of = (
        get(social, f"REPORT#{REPORT_BY}", "META"),
        get(social, f"REPORT#{REPORT_OF}", "META"),
    )
    assert "reporterId" not in by and by["targetId"] == ADMINS_POST
    assert of["targetId"] == events.DELETED and "targetOwnerId" not in of
    assert of["reporterId"] == world["ids"][THIRD]
    # Their case stays, like a report, with them cut out: no reporter, off
    # their list, and its history names `deleted`.
    case = get(social, f"CASE#{CASE}", "META")
    assert "reporterId" not in case and "GSI1PK" not in case
    assert case["history"][0]["by"] == events.DELETED
    assert case["history"][1]["by"] == world["ids"][ADMIN]
    assert (case["status"], case["sessionId"]) == ("seen", THIRD_SESSION)
    # Still open, but the exact place where they stood is rounded at once,
    # as a close rounds it, its accuracy dropped (CA3).
    assert case["place"] == {"lat": Decimal("31.263"), "lon": Decimal("34.802")}
    # Their messages stay too, the same way: the side they wrote from and
    # the words, the writer `deleted`, off their index. The admin's stay
    # the admin's.
    theirs = get(social, f"CASE#{CASE}", f"MSG#{MESSAGE}")
    assert (theirs["authorId"], theirs["from"]) == (events.DELETED, "reporter")
    assert theirs["text"] == "Still under the bench." and "GSI1PK" not in theirs
    admins = get(social, f"CASE#{CASE}", f"MSG#{ADMINS_MESSAGE}")
    assert admins["authorId"] == world["ids"][ADMIN]
    # On the admin's case: their "I'm going" names `deleted` in the
    # history, they leave who is going and who said it is OK (H6), and
    # their message there is cut out of the same way.
    other = get(social, f"CASE#{ADMINS_CASE}", "META")
    assert [h["by"] for h in other["history"]] == [world["ids"][ADMIN], events.DELETED]
    assert other["reporterId"] == world["ids"][ADMIN] and other["status"] == "going"
    assert "goingBy" not in other and "okBy" not in other
    answer = get(social, f"CASE#{ADMINS_CASE}", f"MSG#{RESPONDERS_MESSAGE}")
    assert (answer["authorId"], answer["from"]) == (events.DELETED, "member")
    # Read by the admin: the deleted person is nobody.
    status, read = call("GET", f"/api/v1/cases/{ADMINS_CASE}", email=ADMIN)
    assert status == 200, read
    assert read["case"]["history"][1]["by"] is None
    assert read["case"]["messages"][0]["name"] is None
    assert read["case"]["messages"][0]["from"] == "member"
    assert read["case"]["going"] == [] and read["case"]["ok"] == []
    # The proposal stays for the desk, with no proposer.
    proposal = get(social, f"PROPOSAL#{PROPOSAL}", "META")
    assert proposal["status"] == "open" and "proposerId" not in proposal
    status, desk = desk_call("GET", "/api/proposals")
    assert status == 200 and desk["proposals"][0]["proposer"] == {
        "username": None,
        "email": None,
    }


def test_the_dataset_keeps_what_they_gave_and_not_their_address(everything):
    """D14 keeps the photos, their sessions and the picks; since #135 (the
    owner's option 2) the address leaves them. Until then this test pinned
    where it stayed. What is left of the person is one hash, pinned too:
    `submitterHash` is an unsalted hash of the address."""
    world = everything
    data = world["data"]
    hashes = {
        s: get(data, f"SESSION#{s}", "META")["submitterHash"]
        for s in (SESSION, THIRD_SESSION)
    }
    delete()
    world["stream"].settle()

    assert holding(data, HELPER) == set()
    for s in (SESSION, THIRD_SESSION):
        session = get(data, f"SESSION#{s}", "META")
        assert "startedBy" not in session
        # Still in the index, under a key that names nobody.
        assert session["GSI2PK"] == "ENTITY#ENCOUNTER"
        assert session["GSI2SK"] == f"{events.DELETED}#{session['startedAt']}"
        assert session["submitterHash"] == hashes[s]
    for photo, session in ((PHOTO, SESSION), (THIRD_PHOTO, THIRD_SESSION)):
        item = get(data, f"PHOTO#{photo}", "META")
        assert "submittedBy" not in item and item["sessionId"] == session
    answer = get(data, f"SESSION#{SESSION}", "PICK")
    assert "pickedBy" not in answer and answer["catId"] == SIMBA
    # A member's allowlist item goes with them.
    assert get(data, f"ADMIN#{HELPER}", "META") is None
    # The admin's encounter, photo and pick are the admin's still.
    assert get(data, f"SESSION#{SECOND}", "META")["startedBy"] == ADMIN
    assert get(data, f"PHOTO#{SECOND_PHOTO}", "META")["submittedBy"] == ADMIN
    assert get(data, f"SESSION#{SECOND}", "PICK")["pickedBy"] == ADMIN


def test_photos_merged_into_another_session_lose_the_address_too(everything):
    """A merge moves the photos and keeps the encounter, with `mergedInto`:
    the job follows it, and clears only this person's photos there."""
    world = everything
    data = world["data"]
    status, _ = desk_call(
        "POST",
        "/api/sessions/merge",
        {"sourceSessionId": THIRD_SESSION, "targetSessionId": SECOND},
    )
    assert status == 200
    assert get(data, f"PHOTO#{THIRD_PHOTO}", "META")["sessionId"] == SECOND
    delete()
    world["stream"].settle()
    assert holding(data, HELPER) == set()
    assert "submittedBy" not in get(data, f"PHOTO#{THIRD_PHOTO}", "META")
    assert get(data, f"PHOTO#{SECOND_PHOTO}", "META")["submittedBy"] == ADMIN


def test_an_admin_who_deletes_their_account_keeps_the_desk(everything):
    """An admin's allowlist item is not a member's: it stays, and so does
    the bootstrap admin's that Terraform writes. What they contributed
    loses their address like anyone's."""
    world = everything
    data = world["data"]
    status, _ = delete(email=ADMIN)
    assert status == 200
    world["stream"].settle()
    assert get(data, f"ADMIN#{ADMIN}", "META") == {
        "PK": f"ADMIN#{ADMIN}",
        "SK": "META",
        "email": ADMIN,
    }
    assert "startedBy" not in get(data, f"SESSION#{SECOND}", "META")
    assert "submittedBy" not in get(data, f"PHOTO#{SECOND_PHOTO}", "META")
    assert "pickedBy" not in get(data, f"SESSION#{SECOND}", "PICK")
    # The member's are untouched.
    assert get(data, f"SESSION#{SESSION}", "META")["startedBy"] == HELPER
    assert get(data, f"ADMIN#{HELPER}", "META")["role"] == "collaborator"


def test_after_deletion_the_address_is_admitted_again_by_an_admin(everything):
    """The member's allowlist item went with the account (#135). While the
    sign-up policy is the allowlist, the address is refused, an ID token
    that outlived the Cognito user (up to an hour after B10b's step) too.
    Added again by an admin, the next call makes a new account with
    nothing of the old one."""
    old = everything["ids"][HELPER]
    delete()
    everything["stream"].settle()
    assert call("GET", "/api/v1/me", email=HELPER)[0] == 403
    status, _ = desk_call("POST", "/api/admins", {"email": HELPER, "role": "user"})
    assert status == 200
    status, me = call("GET", "/api/v1/me", email=HELPER)
    assert status == 200
    assert me["userId"] != old
    assert me["counters"]["all"] == {"catsMet": 0, "encounters": 0}
    assert me["terms"]["required"] is True


# ---------------------------------------------------- stopping and starting


def _normal(items):
    """The tables without the moments things were written, which differ
    between two runs by the clock alone."""
    out = {}
    for item in items:
        out[(item["PK"], item["SK"])] = {
            k: v for k, v in item.items() if not re.search(r"(At|countedAt)$", k)
        }
    return out


def _restore(table, items):
    for item in scan(table):
        table.delete_item(Key={"PK": item["PK"], "SK": item["SK"]})
    for item in items:
        table.put_item(Item=item)


def test_every_step_run_twice_and_the_whole_job_again_end_the_same(
    everything, monkeypatch
):
    """Running a step again is what happens when the job is stopped after
    it (a timeout, a failure, a change delivered twice): the mapping
    starts it over before `deletionStep` moves on. Each step is run twice
    here, then every change of the first run is delivered again, and the
    tables are compared with a plain run's."""
    world = everything
    stream = world["stream"]
    before = stream.seen
    delete()
    start = scan(world["social"])
    start_data = scan(world["data"])

    stream.settle()
    plain = _normal(scan(world["social"]))
    plain_data = _normal(scan(world["data"]))

    _restore(world["social"], start)
    _restore(world["data"], start_data)
    stream.seen = before
    twice = []
    for index, step in enumerate(events.DELETION_STEPS):

        def run(profile, step=step):
            step(profile)
            twice.append(step.__name__)
            step(events._get(profile["PK"], "PROFILE") or profile)

        monkeypatch.setattr(
            events,
            "DELETION_STEPS",
            events.DELETION_STEPS[:index] + (run,) + events.DELETION_STEPS[index + 1 :],
        )
    records = []
    handle = events.handler

    def keep(event, context):
        records.extend(event["Records"])
        return handle(event, context)

    monkeypatch.setattr(events, "handler", keep)
    stream.settle()
    assert len(twice) == len(events.DELETION_STEPS)
    assert _normal(scan(world["social"])) == plain
    assert _normal(scan(world["data"])) == plain_data

    # The whole job again: every change it caused, delivered once more.
    assert handle({"Records": records}, None) == {"batchItemFailures": []}
    stream.settle()
    assert _normal(scan(world["social"])) == plain
    assert _normal(scan(world["data"])) == plain_data
    assert recount.differences(scan(world["social"])) == []


def test_the_rate_counters_are_the_member_apis_own():
    """The job deletes the counters `limits.take` keeps for each action;
    held to the actions src/app/handler.py counts."""
    source = (
        Path(__file__).resolve().parents[2] / "src" / "app" / "handler.py"
    ).read_text()
    found = set()
    for match in re.finditer(
        r'limits\.take\(\s*social_table,\s*f"\{[^}]+\}#(\w+)(#\{(?:cat|case)_id\})?",\s*\w+,\s*(\d+)',
        source,
    ):
        action, per, window = match.group(1), match.group(2), int(match.group(3))
        found.add((action, window, (per or "").strip("#{}") or None))
    expected = {
        (a, w, None) for w, actions in events.RATE_ACTIONS.items() for a in actions
    }
    expected |= {
        (a, w, "cat_id")
        for w, actions in events.RATE_ACTIONS_PER_CAT.items()
        for a in actions
    }
    expected |= {
        (a, w, "case_id")
        for w, actions in events.RATE_ACTIONS_PER_CASE.items()
        for a in actions
    }
    assert found == expected


# ------------------------------------------------- the Cognito user (B10b)

HELPERS_SIGN_IN = "Google_100000000000000000002"
ADMINS_SIGN_IN = "Google_100000000000000000001"


class Recording:
    """The Cognito client, every Admin call written down with the social
    table as it was at that moment. `fail` makes the next calls raise."""

    def __init__(self, social):
        self.client = boto3.client("cognito-idp", region_name="us-east-1")
        self.exceptions = self.client.exceptions
        self.social = social
        self.calls = []
        self.fail = None

    def _call(self, name, **kwargs):
        self.calls.append((name, kwargs["Username"], _normal(scan(self.social))))
        if self.fail:
            raise ClientError({"Error": {"Code": self.fail, "Message": "no"}}, name)
        return getattr(self.client, name)(**kwargs)

    def admin_user_global_sign_out(self, **kwargs):
        return self._call("admin_user_global_sign_out", **kwargs)

    def admin_delete_user(self, **kwargs):
        return self._call("admin_delete_user", **kwargs)


@pytest.fixture
def pool(everything, monkeypatch):
    """A user pool in moto with HELPER's and the admin's Google users."""
    cognito = boto3.client("cognito-idp", region_name="us-east-1")
    pool_id = cognito.create_user_pool(PoolName="bgucats-admins")["UserPool"]["Id"]
    for username, email in ((HELPERS_SIGN_IN, HELPER), (ADMINS_SIGN_IN, ADMIN)):
        cognito.admin_create_user(
            UserPoolId=pool_id,
            Username=username,
            UserAttributes=[{"Name": "email", "Value": email}],
        )
    recording = Recording(everything["social"])
    monkeypatch.setattr(events, "COGNITO_USER_POOL_ID", pool_id)
    monkeypatch.setattr(events, "_cognito", recording)
    everything["pool"] = pool_id
    everything["cognito"] = recording
    return everything


def delete_signed_in(email=HELPER, username=HELPERS_SIGN_IN):
    """`DELETE /me` with the ID token's claims as API Gateway passes them."""
    event = {
        "requestContext": {
            "http": {"method": "DELETE", "path": "/api/v1/me"},
            "authorizer": {
                "jwt": {"claims": {"email": email, "cognito:username": username}}
            },
        },
        "body": json.dumps({"confirm": "delete"}),
    }
    answer = handler.handler(event, None)
    return answer["statusCode"], json.loads(answer["body"])


def users(world):
    listing = boto3.client("cognito-idp", region_name="us-east-1").list_users(
        UserPoolId=world["pool"]
    )
    return {u["Username"] for u in listing["Users"]}


def test_the_person_is_signed_out_and_their_cognito_user_deleted_first(pool):
    world, me = pool, pool["ids"][HELPER]
    assert delete_signed_in() == (200, {"deleting": True})
    profile = get(world["social"], f"USER#{me}", "PROFILE")
    assert profile["cognitoUser"] == HELPERS_SIGN_IN
    marked = _normal(scan(world["social"]))

    world["stream"].settle()

    # Both calls, for this person, in that order, with the tables as
    # `DELETE /me` left them: no item deleted yet.
    assert [(name, user) for name, user, _ in world["cognito"].calls] == [
        ("admin_user_global_sign_out", HELPERS_SIGN_IN),
        ("admin_delete_user", HELPERS_SIGN_IN),
    ]
    assert all(tables == marked for _, _, tables in world["cognito"].calls)
    # Their user is gone from the pool; the admin's is not.
    assert users(world) == {ADMINS_SIGN_IN}
    # And the rest of the job ran as before.
    assert holding(world["social"], me) == set()
    assert holding(world["social"], HELPERS_SIGN_IN) == set()
    assert recount.differences(scan(world["social"])) == []


def test_the_job_again_and_a_user_already_gone_end_the_same(pool):
    world = pool
    stream = world["stream"]
    before = stream.seen
    delete_signed_in()
    start = scan(world["social"])
    stream.settle()  # asserts that no change failed, here and below
    plain = _normal(scan(world["social"]))
    assert users(world) == {ADMINS_SIGN_IN}

    # The whole job again, from `DELETE /me`'s change: the user is already
    # gone from Cognito, which is success.
    for _ in range(2):
        _restore(world["social"], start)
        stream.seen = before
        stream.settle()
        assert _normal(scan(world["social"])) == plain
    assert users(world) == {ADMINS_SIGN_IN}
    # Each run asked Cognito: the later ones were told the user was gone.
    assert [name for name, _, _ in world["cognito"].calls] == [
        "admin_user_global_sign_out",
        "admin_delete_user",
        "admin_user_global_sign_out",
        "admin_user_global_sign_out",
    ]


@pytest.mark.parametrize("error", ["TooManyRequestsException", "InternalErrorException"])
def test_a_failure_of_cognito_stops_the_job_before_the_tables(pool, error):
    """Throttled, or unreachable: the change is reported failed, so the
    mapping delivers it again, and nothing in the tables has moved."""
    world, me = pool, pool["ids"][HELPER]
    stream = world["stream"]
    delete_signed_in()
    marked = _normal(scan(world["social"]))
    now = stream._snapshot()
    records = stream._records(stream.seen, now)
    stream.seen = now

    world["cognito"].fail = error
    answer = events.handler({"Records": records}, None)
    assert len(answer["batchItemFailures"]) == 1
    assert _normal(scan(world["social"])) == marked
    profile = get(world["social"], f"USER#{me}", "PROFILE")
    assert (profile["status"], int(profile["deletionStep"])) == ("deleting", 0)
    assert HELPERS_SIGN_IN in users(world)

    # The mapping's retry, with Cognito answering again: the job finishes.
    world["cognito"].fail = None
    assert events.handler({"Records": records}, None) == {"batchItemFailures": []}
    stream.settle()
    assert users(world) == {ADMINS_SIGN_IN}
    assert holding(world["social"], me) == set()


def test_with_no_cognito_user_recorded_the_job_still_runs(pool):
    """No `cognito:username` kept (every ID token the app sends has one,
    but an account marked before B10b has none): the step says so in the
    log and the tables are deleted as before."""
    world, me = pool, pool["ids"][HELPER]
    assert delete()[0] == 200
    world["stream"].settle()
    assert world["cognito"].calls == []
    assert holding(world["social"], me) == set()
    assert HELPERS_SIGN_IN in users(world)


def test_the_job_knows_every_status_a_case_can_have():
    """The job finds a person's changes, "I'm going" and "OK" through the
    list of cases by status (`CASES#{status}`): it must know every status
    there is, a deleted case's included."""
    from common import cases

    assert events.CASE_STATUSES == (*cases.STATUSES, cases.DELETED)


def test_the_job_rounds_a_place_as_a_close_does():
    """A deleted reporter's open case has its place rounded by the job
    (src/events), a close by the member API: the same three decimals."""
    from common import cases

    assert events.CASE_PLACE_DECIMALS == cases.PLACE_DECIMALS
    place = {"lat": Decimal("31.2625371"), "lon": Decimal("-34.8019994"), "accuracyM": 7}
    assert events._rounded_place(place) == cases.rounded_place(place)
