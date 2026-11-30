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


def test_with_the_flag_off_the_list_has_no_switches(app, open_app):
    _page, panel = people_panel(open_app)
    panel.locator(".row.person", has_text="@collaborator").wait_for()
    assert panel.get_by_role("switch").count() == 0
    assert panel.locator(".cases-switch").count() == 0
