// People: a person's page, opened from their name on a post, and the people
// you blocked. Both were in friends.js (E7) until friends were removed on
// 2026-12-02, by the owner's decision: no friends list, no invite link, no
// "friends since" and no friends in common.
//
// "Block" is on anyone's page (B8); the people you blocked are listed,
// with "Unblock", from the profile. "Report" is beside it (B8b,
// report.js).

import { html, useEffect, useState } from "../vendor/preact-htm.js";
import { block, blocks as loadBlocks, person as loadPerson, personPosts, unblock } from "./data.js";
import { Avatar } from "./feed.js";
import { t } from "./i18n.js";
import { CatFace, Empty } from "./mascot.js";
import { glass } from "./motion.js";
import { openReport } from "./report.js";
import { get, pop, push, set } from "./store.js";
import { Icon, confirm, openMenu, toast } from "./ui.js";

// A person's photo or initials; you, until you choose a photo, are the
// cat's face, as on Home.
export function Face({ person, size = 44 }) {
  if (person.me && !person.avatar) {
    return html`<span class="me-avatar" aria-hidden="true" style=${{ "--size": `${size}px` }}>
      <${CatFace} size=${Math.round(size * 0.7)} />
    </span>`;
  }
  return html`<${Avatar} person=${person} size=${size} />`;
}

// "Block Maya?", then the block. -> true once they are blocked.
async function blockPerson(person) {
  const name = person.displayName || person.username;
  const yes = await confirm({
    title: t("block.title", { name }),
    body: t("block.body"),
    button: t("block.button"),
    danger: true,
  });
  if (!yes) return false;
  try {
    await block(person.userId);
    // The feed already on screen drops their posts at once (feed.js).
    set({ keptApart: [...(get().keptApart || []), person.userId] });
    toast(t("block.done", { name }));
    return true;
  } catch (err) {
    toast(t("error.generic", { message: err.message }));
    return false;
  }
}

// "Report", the last and red.
const reportItem = (person) => ({
  label: t("report.report"),
  icon: "flag",
  danger: true,
  pick: () => openReport({ type: "user", id: person.userId, name: person.displayName || person.username }),
});

// ------------------------------------------------------------ a person

// A person's page: who they are, how many cats they found, and what they
// posted lately.
export function PersonPage({ userId }) {
  const [person, setPerson] = useState(null);
  const [posts, setPosts] = useState(null);
  const [failed, setFailed] = useState(null);
  useEffect(() => {
    let live = true;
    loadPerson(userId)
      .then((answer) => live && setPerson(answer.person))
      .catch((err) => live && setFailed(err.code === "gone" ? t("person.gone") : t("error.generic", { message: err.message })));
    personPosts(userId)
      .then((answer) => live && setPosts(answer.cards))
      .catch(() => live && setPosts([]));
    return () => {
      live = false;
    };
  }, [userId]);

  if (failed) return html`<p class="empty" role="alert">${failed}</p>`;
  if (!person) return html`<p class="loading" role="status">${t("feed.loading")}</p>`;
  const name = person.displayName || person.username;
  const shown = (posts || []).filter((card) => card.photos[0]);
  const menu = (e) =>
    openMenu(e.currentTarget, {
      label: t("person.optionsFor", { name }),
      items: [
        // Blocked, their page is gone: back to where one came from.
        { label: t("block.block"), icon: "block", pick: async () => (await blockPerson(person)) && pop() },
        reportItem(person),
      ],
    });
  return html`${!person.me &&
    html`<div class="person-top">
      <button type="button" class="glass-icon" ref=${glass} aria-label=${t("person.optionsFor", { name })} aria-haspopup="menu" onClick=${menu}>
        <${Icon} name="more" size=${22} width=${2.4} />
      </button>
    </div>`}
    <div class="person-page" data-person=${person.userId}>
    <${Face} person=${person} size=${96} />
    <div class="person-names">
      <h1 class="person-name">${name}</h1>
      <span class="person-username">@${person.username}</span>
    </div>
    <div class="person-chips">
      <span class="person-chip accent">${t("person.found", { count: person.found })}</span>
      ${person.me && html`<span class="person-chip">${t("person.you")}</span>`}
    </div>
    <div class="card-head person-posts-head">
      <h2 class="card-title">${t("person.posts")}</h2>
      ${shown.length > 0 && html`<span class="card-count">${t("person.latest")}</span>`}
    </div>
    ${shown.length > 0 &&
    html`<div class="person-posts">
      ${shown.map((card) => {
        const label = card.cat?.name || t("post.photo");
        const photo = html`<img src=${card.photos[0].thumb} alt=${label} loading="lazy" decoding="async" />`;
        return card.cat
          ? html`<button
              type="button"
              key=${card.postId}
              data-post=${card.postId}
              aria-label=${t("home.openPost", { name: label })}
              onClick=${() => push("cat", { catId: card.cat.catId, title: card.cat.name || t("cat.noName") })}
            >
              ${photo}
            </button>`
          : html`<div key=${card.postId} data-post=${card.postId}>${photo}</div>`;
      })}
    </div>`}
    ${posts && !shown.length && html`<p class="card-empty">${t("person.noPosts", { name })}</p>`}
  </div>`;
}

// ------------------------------------------------------------ blocked people

// The people you blocked, so there is somewhere to unblock from. The
// prototype has no such list (G4); it opens from the profile.
export function Blocked() {
  const [people, setPeople] = useState(null);
  const [failed, setFailed] = useState(false);
  useEffect(() => {
    let live = true;
    loadBlocks()
      .then((answer) => live && setPeople(answer.people))
      .catch(() => live && setFailed(true));
    return () => {
      live = false;
    };
  }, []);

  const lift = async (person) => {
    try {
      await unblock(person.userId);
      set({ keptApart: (get().keptApart || []).filter((id) => id !== person.userId) });
      setPeople((now) => now.filter((p) => p.userId !== person.userId));
      toast(t("block.lifted", { name: person.displayName || person.username }));
    } catch (err) {
      toast(t("error.generic", { message: err.message }));
    }
  };

  return html`<div class="list-page blocked-page">
    <h1 class="page-title">${t("block.listTitle")}</h1>
    <p class="page-lead">${t("block.listLead")}</p>
    ${people?.length > 0 &&
    html`<section class="card people-list" aria-label=${t("block.listTitle")}>
      ${people.map(
        (person) => html`<div class="people-row" key=${person.userId} data-person=${person.userId}>
          <span class="people-who">
            <${Face} person=${person} size=${46} />
            <span class="people-words">
              <span class="people-name">${person.displayName || person.username}</span>
              <span class="people-sub">@${person.username}</span>
            </span>
          </span>
          <button type="button" class="unblock" onClick=${() => lift(person)}>${t("block.unblock")}</button>
        </div>`,
      )}
    </section>`}
    ${people && !people.length && html`<${Empty} line=${t("block.none")} />`}
    ${!people && failed && html`<p class="empty" role="alert">${t("block.failed")}</p>`}
    ${!people && !failed && html`<p class="loading" role="status">${t("feed.loading")}</p>`}
  </div>`;
}
