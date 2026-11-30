"""common.cases: the one place every cases route asks who may open a case
and who may act on one (09-cases.md, H1)."""

import pytest

from common import cases

ON = {"social": True, "cases": True}
OFF = {"social": True}


@pytest.mark.parametrize("flags", [OFF, {}, None, {"cases": False}])
def test_nothing_while_the_flag_is_off(flags):
    marked = {"casesMember": True, "casesResponder": True}
    for role in ("admin", "user"):
        assert not cases.may_open(marked, role, flags)
        assert not cases.may_act(marked, role, flags)
    assert not cases.enabled(flags)


def test_with_the_flag_on_a_user_has_their_own_marks():
    assert not cases.may_open({}, "user", ON)
    assert not cases.may_act({}, "user", ON)
    assert cases.may_open({"casesMember": True}, "user", ON)
    assert not cases.may_act({"casesMember": True}, "user", ON)
    assert cases.may_act({"casesResponder": True}, "user", ON)
    assert not cases.may_open({"casesResponder": True}, "user", ON)


def test_an_admin_is_both_mark_or_no_mark():
    assert cases.may_open({}, "admin", ON)
    assert cases.may_act({}, "admin", ON)


@pytest.mark.parametrize("status", ["banned", "deleting"])
def test_a_banned_or_departing_person_is_neither(status):
    marked = {"casesMember": True, "casesResponder": True, "status": status}
    assert not cases.may_open(marked, "user", ON)
    assert not cases.may_act(marked, "user", ON)


def test_the_marks_as_stored():
    assert cases.marks(None) == {"casesMember": False, "casesResponder": False}
    assert cases.marks({"casesMember": True}) == {
        "casesMember": True,
        "casesResponder": False,
    }
