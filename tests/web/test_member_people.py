"""People (B5, E7): a person's page, opened from a post's author. Friends
were removed on 2026-12-02, by the owner's decision: Home has no Friends
card or button, no page or link makes a friend, a person's page says
nothing of friends, and a name vote is no card in the feed, not even one
the phone kept from before. The seeded campus has the collaborator, who
met and posted Mitzi, and the admin."""

import json

from .localapp import ADMIN, COLLABORATOR
from .test_member_capture import frame
from .test_member_home import home, loaded


def test_a_posts_author_opens_their_page(app, open_member_app, shot):
    page = open_member_app(ADMIN)
    post = page.locator("article.post").first
    post.wait_for()
    post.get_by_role("button", name="collaborator", exact=True).click()
    page.wait_for_selector("[data-page=person][data-state=shown]")
    person = page.locator("[data-page=person]")
    person.locator(".person-name").wait_for()
    assert person.locator(".person-name").inner_text() == "collaborator"
    assert person.locator(".person-username").inner_text() == "@collaborator"
    # How many cats they found, and nothing about friends.
    assert [c.inner_text() for c in person.locator(".person-chip").all()] == ["1 cat found"]
    loaded(page, "[data-page=person] .person-posts")
    assert person.locator(".person-posts img").count() == 1
    page.wait_for_timeout(600)  # the page has slid in
    shot(page, "member-person")
    # A post of a cat opens the cat.
    person.locator(".person-posts button").click()
    page.wait_for_selector("[data-page=cat][data-state=shown]")
    assert page.locator("[data-page=cat] h1").inner_text() == "Mitzi"


def test_home_has_no_friends(open_member_app):
    page = home(open_member_app)
    loaded(page, ".my-posts")
    assert page.locator(".friends-card, .friends-button").count() == 0
    assert "Friends" not in page.locator("[data-tab-page=home]").inner_text()
    # The profile neither.
    page.locator(".me-pill").click()
    page.wait_for_selector("[data-page=profile][data-state=shown]")
    assert "friend" not in page.locator("[data-page=profile]").inner_text().lower()


def test_an_old_invite_link_does_nothing(app, open_member_app):
    """A link sent before friends were removed: the app opens as it always
    does, keeps nothing, and asks the server for nothing."""
    asked = []
    page = frame(open_member_app, ADMIN)
    page.on("request", lambda r: asked.append(r.url) if "/invites/" in r.url else None)
    page.goto(page.url.split("?")[0] + "?browser&invite=abcdefghjk")
    page.wait_for_selector("[data-screen=frame]")
    page.wait_for_selector("article.post")
    assert asked == []
    assert page.evaluate("localStorage.getItem('bgucats.invite')") is None


def test_a_name_vote_makes_no_card_in_the_feed(app, open_member_app):
    cat = app.data["cats"]["Mitzi"]
    status, _ = app.api("POST", f"/api/v1/cats/{cat}/names", {"name": "Mango"}, email=COLLABORATOR)
    assert status == 200
    page = open_member_app(ADMIN)
    page.wait_for_selector("article.post")
    assert page.locator("article.vote-card").count() == 0
    assert app.api("GET", "/api/v1/feed", email=ADMIN)[1]["cards"][0]["postId"]


def test_a_vote_card_the_phone_kept_from_before_is_not_drawn(app, open_member_app):
    """With no signal the feed opens from what the phone kept, which may be
    a page from before 2026-12-02 with a friends' vote card in it."""
    page = frame(open_member_app)
    page.wait_for_selector("article.post")
    old_card = {
        "type": "vote",
        "cardId": "vote-01JD0000000000000000000CA1",
        "createdAt": "2026-11-30T10:00:00.000000Z",
        "cat": {"catId": "01JD0000000000000000000CA1", "name": "Mitzi", "cover": None},
        "name": "Mango",
        "voters": [{"userId": "u-old", "username": "old", "displayName": "Old", "avatar": None}],
        "friendsVoted": 1,
        "poll": {"options": [], "total": 1, "myVote": None},
    }
    page.evaluate(
        """(card) => {
          const key = Object.keys(localStorage).find((k) => k.startsWith("bgucats.feed."));
          const kept = JSON.parse(localStorage.getItem(key));
          kept.cards.unshift(card);
          localStorage.setItem(key, JSON.stringify(kept));
        }""",
        old_card,
    )
    page.route("**/api/v1/feed*", lambda route: route.abort())
    page.reload()
    page.wait_for_selector("[data-screen=frame]")
    page.locator(".feed-note").wait_for()
    assert page.locator("article.post").count() == 1
    assert page.locator("article.vote-card").count() == 0
    kept = page.evaluate(
        "JSON.parse(localStorage.getItem(Object.keys(localStorage).find((k) => k.startsWith('bgucats.feed.'))))"
    )
    assert any(c.get("type") == "vote" for c in kept["cards"]), json.dumps(kept)[:200]
