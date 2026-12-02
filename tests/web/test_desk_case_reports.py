"""A reported case on the desk's Queue (H6, 2, Part 2; 09-cases.md,
"Moderation", CA8): the Reported section draws it with what is wrong, the
words, the photos, its status, who opened it and how many of their cases
were false reports, and two answers: "Leave it" and "False report", which
closes it as an admin's close does. Never "Hide". The seeded collaborator
opens a made-up case from the encounter behind their post of Mitzi."""

import pytest
from ulid import ULID

from admin import handler as admin_handler
from app import handler as app_handler

from .localapp import ADMIN, COLLABORATOR

CASE = "01JD0000000000000000000CS1"


@pytest.fixture
def reported_case(app, monkeypatch):
    for module in (admin_handler, app_handler):
        monkeypatch.setitem(module.__dict__, "FLAGS", {**module.FLAGS, "cases": True})
    for who in (ADMIN, COLLABORATOR):
        app.api("POST", "/api/v1/me/terms", {"version": app_handler.TERMS_VERSION}, email=who)
    status, answer = app.api(
        "PUT", "/api/cases/settings", {"number": "+1 (555) 010-0199", "label": "Made up"}
    )
    assert status == 200, answer
    post = next(
        i
        for i in app.social.scan()["Items"]
        if i["PK"].startswith("POST#") and i["SK"] == "META"
    )
    status, answer = app.api(
        "POST",
        "/api/v1/cases",
        {
            "caseId": CASE,
            "sessionId": post["sessionId"],
            "photoIds": post["photoIds"][:2],
            "kinds": ["hurt", "limping"],
            "text": "Under the bench by the library.",
            "urgency": "now",
            "canStay": "back",
        },
        email=COLLABORATOR,
    )
    assert status == 200, answer
    body = {
        "reportId": str(ULID()),
        "targetType": "case",
        "targetId": CASE,
        "reason": "not_cat",
        "note": "This is a drawing",
    }
    assert app.api("POST", "/api/v1/reports", body, email=ADMIN) == (200, {"reported": True})
    return app


def case_card(open_app):
    page = open_app(ADMIN)
    card = page.locator("article.report")
    card.wait_for()
    return page, card


def test_the_desk_draws_a_reported_case_with_its_two_answers(reported_case, open_app, shot):
    page, card = case_card(open_app)
    text = card.inner_text()
    assert "A case: a cat that needs help" in text
    assert "1 person reported it" in text
    assert "hurt or bleeding, limping · now · nobody has looked yet" in text
    assert "Opened by @collaborator · no false reports" in text
    assert "Under the bench by the library." in text
    assert "not a cat · “This is a drawing”" in text
    assert card.locator(".thumb img").count() == 2
    assert card.locator(".thumb .kill").count() == 0
    assert [b.inner_text() for b in card.locator(".card-actions button").all()] == [
        "Leave it",
        "False report",
    ]
    page.wait_for_function(
        "[...document.querySelectorAll('article.report img')].every(i => i.complete)"
    )
    shot(page, "queue-report-case")


def test_leaving_it_closes_the_reports_and_the_case_stays_open(reported_case, open_app):
    page, card = case_card(open_app)
    card.get_by_role("button", name="Leave it").click()
    page.wait_for_selector(".toast:has-text('Reports closed')")
    card.wait_for(state="detached")
    case = reported_case.api("GET", f"/api/v1/cases/{CASE}", email=ADMIN)[1]["case"]
    assert case["status"] in ("sent", "seen") and case["outcome"] is None


def test_false_report_closes_the_case_and_counts_on_its_reporter(reported_case, open_app):
    page, card = case_card(open_app)
    card.get_by_role("button", name="False report").click()
    page.get_by_role("button", name="Close as false report").click()
    page.wait_for_selector(".toast:has-text('Case closed as a false report')")
    card.wait_for(state="detached")
    case = reported_case.api("GET", f"/api/v1/cases/{CASE}", email=ADMIN)[1]["case"]
    assert (case["status"], case["outcome"]) == ("closed", "false_report")
    people = reported_case.api("GET", "/api/people")[1]["people"]
    collaborator = next(p for p in people if p["email"] == COLLABORATOR)["userId"]
    profile = reported_case.social.get_item(
        Key={"PK": f"USER#{collaborator}", "SK": "PROFILE"}
    )["Item"]
    assert int(profile["casesFalseReports"]) == 1
