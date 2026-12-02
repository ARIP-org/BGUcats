"""Cases (H6, 2, Part 2): Report on a case (09-cases.md, "Moderation"; the
owner's CA8 of 2026-12-01).

A member reports a case as a post: the same reasons, note, answer and
daily limit. A report never hides or closes a case, however many there
are; it goes to the admins. The desk's queue shows the case as an admin
needs it, and an admin answers `dismiss`, or `remove`, which closes the
case as a false report exactly as an admin's close does (the events
Lambda carries it out: the desk's role does not reach a case). `hide` is
refused.

Runs the member API, the desk's API and the events Lambda together, on
made-up people. HELPER reports the case; THIRD, FOURTH, FIFTH, SIXTH and
ADMIN report it.
"""

import json

import pytest
from boto3.dynamodb.types import TypeSerializer
from ulid import ULID

from app import handler
from common import cases, reports
from events import handler as events

from .test_cases import flag
from .test_cases_open import CASE, body
from .test_cases_respond import close, desk, going, open_case, stored  # noqa: F401
from .test_friends import THIRD, people  # noqa: F401  (the fixture)
from .test_me import ADMIN, HELPER, aws, call  # noqa: F401  (the fixture)
from .test_posts import campus  # noqa: F401
from .test_reports import FOURTH, desk_call, queue, report, resolve, world  # noqa: F401

FIFTH, SIXTH = "fifth@example.com", "sixth@example.com"
OTHER_CASE = "01JD0000000000000000000CS7"
PLACE = {"lat": 31.262345, "lon": 34.801234, "accuracyM": 8}


@pytest.fixture
def reporters(desk):  # noqa: F811
    """Five members besides the case's reporter, and HELPER's case open."""
    for who in (FIFTH, SIXTH):
        desk["data"].put_item(
            Item={"PK": f"ADMIN#{who}", "SK": "META", "email": who, "role": "user"}
        )
        desk["me"][who] = call("GET", "/api/v1/me", email=who)[1]
    open_case(text="Bleeding by the library", place=PLACE)
    desk["stream"].settle()
    return desk


def report_case(who, case_id=CASE, reason="not_cat", note=None, report_id=None):
    return report(who, target=case_id, kind="case", reason=reason, note=note, report_id=report_id)


def profile(state, who):
    user_id = state["me"][who]["userId"]
    return state["social"].get_item(Key={"PK": f"USER#{user_id}", "SK": "PROFILE"})["Item"]


def test_a_member_reports_a_case_and_learns_nothing(reporters):
    assert report_case(THIRD, note="  A drawing of a cat,\nnot a cat.  ") == (
        200,
        {"reported": True},
    )
    # Their own, one that is not there, one deleted: the same answer, and
    # nothing joins the queue.
    assert report_case(HELPER) == (200, {"reported": True})
    assert report_case(THIRD, case_id="01JD0000000000000000000XXX") == (200, {"reported": True})
    open_case(caseId=OTHER_CASE)
    assert call("DELETE", f"/api/v1/cases/{OTHER_CASE}", email=HELPER)[0] == 200
    assert report_case(FOURTH, case_id=OTHER_CASE) == (200, {"reported": True})
    reporters["stream"].settle()
    (entry,) = queue()
    assert entry["target"]["caseId"] == CASE and entry["people"] == 1
    (one,) = entry["reports"]
    assert (one["reason"], one["note"]) == ("not_cat", "A drawing of a cat,\nnot a cat.")
    # The admins are emailed, with nothing anyone wrote.
    (mail,) = reporters["mail"].sent
    assert mail["Message"].startswith("A case was reported")
    assert "drawing" not in mail["Message"] and "library" not in mail["Message"]
    assert "hidden" not in mail["Message"]


def test_five_reports_leave_it_open_and_listed_and_the_queue_shows_it_once(reporters):
    for who in (THIRD, FOURTH, FIFTH, SIXTH, ADMIN):
        assert report_case(who, reason="spam") == (200, {"reported": True})
    reporters["stream"].settle()
    assert stored(reporters)["status"] == "sent"
    listed = call("GET", "/api/v1/cases", email=FOURTH)[1]["cases"]
    assert [c["caseId"] for c in listed] == [CASE]
    assert call("GET", f"/api/v1/cases/{CASE}", email=FOURTH)[0] == 200
    reporters["stream"].settle()  # the first other reader made it seen

    (entry,) = queue()
    assert entry["people"] == 5 and len(entry["reports"]) == 5
    target = entry["target"]
    assert target["type"] == "case"
    assert (target["status"], target["outcome"]) == ("seen", None)
    assert target["kinds"] == ["hurt", "limping"]  # in the form's order
    assert target["text"] == "Bleeding by the library"
    assert target["urgency"] == "today"
    assert len(target["photos"]) == 2 and "derived/" in target["photos"][0]["thumbUrl"]
    # Who reported the case, and how many of their cases were false reports.
    assert target["reporter"] == reporters["me"][HELPER]["username"]
    assert (target["falseReports"], target["stopped"]) == (0, False)
    # Never the place, and usernames, never anyone's email.
    everything = json.dumps(entry)
    assert "31.26" not in everything and "34.80" not in everything
    assert HELPER not in everything and THIRD not in everything


def test_the_queue_follows_the_cases_status(reporters):
    assert report_case(THIRD) == (200, {"reported": True})
    reporters["stream"].settle()
    assert queue()[0]["target"]["status"] == "sent"
    assert going(FOURTH)[0] == 200
    reporters["stream"].settle()
    assert queue()[0]["target"]["status"] == "going"
    assert close("vet")[0] == 200
    reporters["stream"].settle()
    assert (queue()[0]["target"]["status"], queue()[0]["target"]["outcome"]) == (
        "closed",
        "vet",
    )


def test_dismiss_closes_the_reports_and_leaves_the_case(reporters):
    for who in (THIRD, FOURTH):
        report_case(who)
    reporters["stream"].settle()
    (entry,) = queue()
    status, answer = resolve(entry["reportId"], "dismiss")
    assert (status, answer["status"], answer["closed"]) == (200, "dismissed", 2)
    reporters["stream"].settle()
    assert queue() == []
    assert queue("dismissed")[0]["people"] == 2
    case = stored(reporters)
    assert case["status"] == "sent" and case.get("outcome") is None
    assert "casesFalseReports" not in profile(reporters, HELPER)


def test_hide_and_ban_are_refused_for_a_case(reporters):
    report_case(THIRD)
    reporters["stream"].settle()
    (entry,) = queue()
    for action in ("hide", "ban"):
        status, answer = resolve(entry["reportId"], action)
        assert status == 400, answer
    assert queue()[0]["people"] == 1
    assert stored(reporters)["status"] == "sent"


def test_remove_closes_it_as_a_false_report_and_the_second_stops_the_reporter(reporters):
    report_case(THIRD)
    reporters["stream"].settle()
    (entry,) = queue()
    status, answer = resolve(entry["reportId"], "remove")
    assert (status, answer["status"]) == (200, "actioned")
    reporters["stream"].settle()

    case = stored(reporters)
    assert (case["status"], case["outcome"], case["GSI2PK"]) == (
        "closed",
        "false_report",
        "CASES#closed",
    )
    # As an admin's close: a history entry naming the admin, the place rounded.
    assert case["history"][-1]["by"] == reporters["me"][ADMIN]["userId"]
    assert set(case["place"]) == {"lat", "lon"}
    assert float(case["place"]["lat"]) == 31.262
    assert int(profile(reporters, HELPER)["casesFalseReports"]) == 1
    assert not profile(reporters, HELPER).get("casesStopped")
    assert queue() == [] and queue("actioned")[0]["target"]["status"] == "closed"

    # The second: a new case, reported and removed, stops the reporter.
    open_case(caseId=OTHER_CASE)
    reporters["stream"].settle()
    report_case(FOURTH, case_id=OTHER_CASE)
    reporters["stream"].settle()
    (entry,) = queue()
    assert entry["target"]["falseReports"] == 1
    assert resolve(entry["reportId"], "remove")[0] == 200
    reporters["stream"].settle()
    assert stored(reporters, OTHER_CASE)["outcome"] == "false_report"
    helper = profile(reporters, HELPER)
    assert (int(helper["casesFalseReports"]), helper["casesStopped"]) == (2, True)
    status, answer = call(
        "POST",
        "/api/v1/cases",
        body(caseId="01JD0000000000000000000CS8"),
        email=HELPER,
    )
    assert (status, answer["code"]) == (403, "stopped")


def test_a_removal_delivered_twice_closes_and_counts_once(reporters):
    for who in (THIRD, FOURTH, FIFTH):
        report_case(who)
    reporters["stream"].settle()
    (entry,) = queue()
    assert resolve(entry["reportId"], "remove")[0] == 200
    reporters["stream"].settle()
    # Every report of the decision came through the stream; and once more.
    for item in reporters["social"].scan()["Items"]:
        if item["PK"].startswith("REPORT#"):
            events.take_report({"dynamodb": {"NewImage": _serialized(item)}})
    assert int(profile(reporters, HELPER)["casesFalseReports"]) == 1
    assert len(stored(reporters)["history"]) == 2


def _serialized(item):
    return {k: TypeSerializer().serialize(v) for k, v in item.items()}


def test_remove_leaves_a_case_already_closed_as_it_ended(reporters):
    report_case(THIRD)
    reporters["stream"].settle()
    assert close("vet")[0] == 200
    reporters["stream"].settle()
    assert resolve(queue()[0]["reportId"], "remove")[0] == 200
    reporters["stream"].settle()
    assert stored(reporters)["outcome"] == "vet"
    assert "casesFalseReports" not in profile(reporters, HELPER)


def test_with_the_cases_flag_off_a_case_is_no_target(reporters, monkeypatch):
    flag(monkeypatch, False)
    status, answer = report_case(THIRD)
    assert status == 400, answer
    assert "case" not in answer["error"]
    flag(monkeypatch, True)
    assert report_case(THIRD) == (200, {"reported": True})


def test_the_twenty_a_day_are_shared_with_every_other_report(reporters, monkeypatch):
    monkeypatch.setattr(handler, "REPORTS_PER_DAY", 2)
    assert report_case(THIRD)[0] == 200
    assert report(THIRD, target="01JD0000000000000000000XXX", kind="user")[0] == 200
    assert report_case(THIRD, report_id=str(ULID()))[0] == 429


def test_the_lists_agree():
    assert "case" in reports.TARGETS and reports.CASE == "case"
    assert reports.CASE_ACTIONS == ("dismiss", "remove")
    assert cases.FALSE_REPORT == "false_report"
