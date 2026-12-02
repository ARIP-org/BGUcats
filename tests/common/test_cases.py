"""common.cases: the one place every cases route asks who may use cases
(09-cases.md, H1, reshaped by H6: the flag alone, no marks)."""

import pytest

from common import cases
from common.api import ApiError

ON = {"social": True, "cases": True}
OFF = {"social": True}
OLD_MARKS = {"casesMember": True, "casesResponder": True}


@pytest.mark.parametrize("flags", [OFF, {}, None, {"cases": False}])
def test_nothing_while_the_flag_is_off(flags):
    for role in ("admin", "user"):
        assert not cases.may_use(OLD_MARKS, flags)
        assert not cases.may_open(OLD_MARKS, flags)
        assert not cases.may_close(OLD_MARKS, role, flags)
    assert not cases.enabled(flags)


def test_with_the_flag_on_every_member_uses_cases_and_no_mark_counts():
    for profile in ({}, OLD_MARKS, {"casesMember": False, "casesResponder": False}):
        assert cases.may_use(profile, ON) and cases.may_open(profile, ON)
        assert not cases.may_close(profile, "user", ON)


def test_an_admin_also_closes():
    assert cases.may_close({}, "admin", ON)


@pytest.mark.parametrize("status", ["banned", "deleting"])
def test_a_banned_or_departing_person_uses_none(status):
    person = {"status": status}
    assert not cases.may_use(person, ON)
    assert not cases.may_open(person, ON)
    assert not cases.may_close(person, "admin", ON)


def test_the_desk_sees_the_stop_alone():
    assert cases.marks(None) == {"casesStopped": False}
    assert cases.marks({**OLD_MARKS, "casesStopped": True}) == {"casesStopped": True}


def test_a_stopped_person_still_uses_cases_but_opens_none():
    """CA8: the stop refuses a new case, not reading or acting on one."""
    stopped = {"casesStopped": True}
    assert cases.stopped(stopped) and not cases.stopped({})
    assert cases.may_use(stopped, ON)
    assert not cases.may_open(stopped, ON)


def test_ok_is_an_outcome_and_two_people_close():
    assert cases.OK in cases.OUTCOMES and cases.FALSE_REPORT in cases.OUTCOMES
    assert cases.OKS_TO_CLOSE == 2
    assert cases.DELETED not in cases.STATUSES


# ------------------------------------------------ how a case moves (H1, 3)


def test_a_case_moves_forward_only():
    allowed = {
        ("sent", "seen"),
        ("sent", "going"),
        ("sent", "closed"),
        ("seen", "going"),
        ("seen", "closed"),
        ("going", "closed"),
    }
    for current in cases.STATUSES:
        for wanted in cases.STATUSES:
            assert cases.moves_forward(current, wanted) == ((current, wanted) in allowed)
    assert not cases.moves_forward("sent", "lost")


def test_the_open_list_is_by_urgency_then_oldest():
    items = [
        {"caseId": "A", "urgency": "wait", "createdAt": "2026-12-01T08:00:00Z"},
        {"caseId": "B", "urgency": "now", "createdAt": "2026-12-01T10:00:00Z"},
        {"caseId": "C", "urgency": "today", "createdAt": "2026-12-01T07:00:00Z"},
        {"caseId": "D", "urgency": "now", "createdAt": "2026-12-01T09:00:00Z"},
    ]
    assert [i["caseId"] for i in sorted(items, key=cases.open_order)] == list("DBCA")


# ------------------------------------------------ the number to call (CA4)


@pytest.mark.parametrize(
    ("sent", "stored"),
    [
        ("+1 (555) 010-0199", "+1 (555) 010-0199"),
        ("  555   0100 ", "555 0100"),
        ("", ""),
        ("   ", ""),
        (None, ""),
        ("1" * cases.NUMBER_MAX, "1" * cases.NUMBER_MAX),
    ],
)
def test_a_number_is_kept_as_typed_with_its_spaces_tidied(sent, stored):
    assert cases.clean_number(sent) == stored


@pytest.mark.parametrize(
    "sent", ["call the vet", "555-0100 ext 2", "+-()", "1" * (cases.NUMBER_MAX + 1), 5550100]
)
def test_a_number_that_is_not_one_is_refused_without_repeating_it(sent):
    with pytest.raises(ApiError) as refused:
        cases.clean_number(sent)
    assert refused.value.status == 400
    assert str(sent) not in refused.value.message


def test_what_a_reporter_is_shown():
    assert cases.call_info(None) is None
    assert cases.call_info({"label": "made up"}) is None
    assert cases.call_info({"number": "555 0100"}) == {"number": "555 0100", "label": ""}
    assert cases.call_info({"number": "555 0100", "label": "Vet"}) == {
        "number": "555 0100",
        "label": "Vet",
    }
