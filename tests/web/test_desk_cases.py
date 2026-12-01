"""Cases (H1, 1): the two marks on "People in the app", the desk's People
screen. "May open cases" and "Responder" are switches on each person, shown
only while the account's `cases` flag is on (09-cases.md, CA1 and CA11).
The seeded collaborator is a made-up person."""

import pytest

from admin import handler as admin_handler
from app import handler as app_handler

from .localapp import ADMIN, COLLABORATOR
from .test_screens import go


def marks_of(app, email):
    people = app.api("GET", "/api/people")[1]["people"]
    one = next(p for p in people if p["email"] == email)
    return one["casesMember"], one["casesResponder"]


def people_panel(open_app):
    page = open_app(ADMIN)
    go(page, "admins", "Only these Google accounts can sign in.")
    panel = page.locator(".app-people")
    panel.wait_for()
    return page, panel


@pytest.fixture
def cases_on(monkeypatch):
    for module in (admin_handler, app_handler):
        monkeypatch.setitem(module.__dict__, "FLAGS", {**module.FLAGS, "cases": True})


def test_an_admin_marks_a_responder_and_the_circle(app, open_app, shot, cases_on):
    page, panel = people_panel(open_app)
    row = panel.locator(".row.person", has_text="@collaborator")
    member = row.get_by_role("switch", name="May open cases")
    responder = row.get_by_role("switch", name="Responder")
    assert not member.is_checked() and not responder.is_checked()
    # An admin is both whatever the marks say: a tag, not two switches.
    admin_row = panel.locator(".row.person", has_text=ADMIN)
    assert admin_row.get_by_role("switch").count() == 0
    assert "admin: opens and acts on cases" in admin_row.inner_text()
    row.scroll_into_view_if_needed()
    shot(page, "people-cases")

    responder.check()
    page.wait_for_selector(".toast:has-text('@collaborator is a responder')")
    assert marks_of(app, COLLABORATOR) == (False, True)
    me = app.api("GET", "/api/v1/me", email=COLLABORATOR)[1]
    assert me["cases"] == {"member": False, "responder": True}

    row = page.locator(".app-people .row.person", has_text="@collaborator")
    row.get_by_role("switch", name="May open cases").check()
    page.wait_for_selector(".toast:has-text('@collaborator may open cases')")
    assert marks_of(app, COLLABORATOR) == (True, True)

    row = page.locator(".app-people .row.person", has_text="@collaborator")
    row.get_by_role("switch", name="Responder").uncheck()
    page.wait_for_selector(".toast:has-text('@collaborator is no longer a responder')")
    assert marks_of(app, COLLABORATOR) == (True, False)
    row = page.locator(".app-people .row.person", has_text="@collaborator")
    assert row.get_by_role("switch", name="May open cases").is_checked()
    assert not row.get_by_role("switch", name="Responder").is_checked()


def test_an_admin_lifts_the_stop_two_false_reports_put_on_a_person(app, open_app, shot, cases_on):
    """Cases (H1, 3): two of a person's cases closed as false reports stop
    their cases (CA8). The People screen shows it beside the switches, with
    "Lift"; lifting it lets them open cases again."""
    people = app.api("GET", "/api/people")[1]["people"]
    collaborator = next(p for p in people if p["email"] == COLLABORATOR)["userId"]
    assert app.api("PUT", f"/api/people/{collaborator}/cases", {"member": True})[0] == 200
    # As the member API's close leaves it after the second false report.
    app.social.update_item(
        Key={"PK": f"USER#{collaborator}", "SK": "PROFILE"},
        UpdateExpression="SET casesStopped = :t, casesFalseReports = :n",
        ExpressionAttributeValues={":t": True, ":n": 2},
    )
    assert app.api("GET", "/api/v1/cases/info", email=COLLABORATOR)[1]["stopped"] is True

    page, panel = people_panel(open_app)
    row = panel.locator(".row.person", has_text="@collaborator")
    stop = row.locator(".cases-stop")
    stop.wait_for()
    assert "cases stopped: false reports" in stop.inner_text()
    # Only on the stopped person.
    assert panel.locator(".cases-stop").count() == 1
    row.scroll_into_view_if_needed()
    shot(page, "people-cases-stopped")

    row.get_by_role("button", name="Lift the stop on @collaborator's cases").click()
    page.get_by_role("button", name="Lift", exact=True).click()
    page.wait_for_selector(".toast:has-text('@collaborator can open cases again')")
    page.locator(".app-people .cases-stop").wait_for(state="detached")
    info = app.api("GET", "/api/v1/cases/info", email=COLLABORATOR)[1]
    assert info["stopped"] is False
    profile = app.social.get_item(Key={"PK": f"USER#{collaborator}", "SK": "PROFILE"})["Item"]
    assert int(profile["casesFalseReports"]) == 2  # the count stays


def test_with_the_flag_off_the_list_has_no_switches(app, open_app):
    _page, panel = people_panel(open_app)
    panel.locator(".row.person", has_text="@collaborator").wait_for()
    assert panel.get_by_role("switch").count() == 0
    assert panel.locator(".cases-switch").count() == 0


def number_panel(open_app):
    page = open_app(ADMIN)
    go(page, "admins", "Only these Google accounts can sign in.")
    panel = page.locator(".cases-number")
    panel.wait_for()
    return page, panel


def test_an_admin_sets_and_clears_the_number_to_call(app, open_app, shot, cases_on):
    """Cases (H1, 2): the number a reporter is shown to call (CA4), on the
    People screen while the `cases` flag is on. None set: a line says that
    no case can be opened. The number is made up (555)."""
    page, panel = number_panel(open_app)
    assert "cases cannot be opened until one is" in panel.inner_text()
    panel.scroll_into_view_if_needed()
    shot(page, "people-cases-no-number")

    panel.get_by_role("textbox", name="Number to call").fill("+1 (555) 010-0199")
    panel.get_by_role("textbox", name="Who answers the number").fill("The campus vet, made up")
    panel.get_by_role("button", name="Save").click()
    page.wait_for_selector(".toast:has-text('The number to call is set')")
    panel = page.locator(".cases-number")
    panel.locator(".cases-number-now").wait_for()
    assert "+1 (555) 010-0199 · The campus vet, made up" in panel.inner_text()
    assert app.api("GET", "/api/cases/settings")[1]["number"] == "+1 (555) 010-0199"
    me = app.api("GET", "/api/v1/cases/info", email=ADMIN)[1]
    assert me == {
        "ready": True,
        "stopped": False,
        "number": "+1 (555) 010-0199",
        "label": "The campus vet, made up",
    }
    panel.scroll_into_view_if_needed()
    shot(page, "people-cases-number")

    panel.get_by_role("textbox", name="Number to call").fill("")
    panel.get_by_role("button", name="Save").click()
    page.wait_for_selector(".toast:has-text('The number to call is cleared')")
    page.locator(".cases-number-none").wait_for()
    assert app.api("GET", "/api/cases/settings")[1]["number"] == ""


def test_with_the_flag_off_there_is_no_number_panel(app, open_app):
    page = open_app(ADMIN)
    go(page, "admins", "Only these Google accounts can sign in.")
    page.locator(".app-people").wait_for()
    assert page.locator(".cases-number").count() == 0
