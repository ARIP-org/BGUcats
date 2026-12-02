// Admin labeling tool, and the installable app users photograph cats
// with. No framework and no build step on purpose: the whole client is a few
// files served straight from S3, which keeps the deploy path to "upload the
// file" and keeps this readable without a toolchain.
//
// Two roles (src/admin/handler.py): admins see everything; users see
// Capture and the cats. The API enforces this on every call — hiding a button
// here is only so nobody is offered an action that would be refused.
//
// It runs only as an installed app. Opened in a browser tab, it shows the
// install page instead (install.js) — before any sign-in, so a user
// never ends up half-using it in a tab that loses its outbox when closed.

import { createCapture } from "./capture.js";
import { barList, columnChart, formatNumber, funnel, meter } from "./charts.js";
import { isInstalled, isNative, showInstallPage } from "./install.js";
import { createRecognition, scoreRow, summarize } from "./recognition.js";
import { api, cachedGet as sharedCachedGet, forgetResponses, onSignedOut, patch, post, put } from "./lib/api.js";
import {
  LOGIN_NOTE_KEY,
  ROLE_KEY,
  claims,
  consumeCallback,
  forgetSignIn,
  getConfig,
  idToken,
  login,
  logout,
  nativeSignIn,
  readTokens,
  saveTokens,
  takeReturnTo,
  useConfig,
} from "./lib/auth.js";

const $ = (sel) => document.querySelector(sel);
const el = (tag, props = {}, kids = []) => {
  const { attrs, ...rest } = props;
  const node = Object.assign(document.createElement(tag), rest);
  for (const [name, value] of Object.entries(attrs || {})) node.setAttribute(name, value);
  for (const kid of [].concat(kids)) {
    if (kid != null && kid !== false) node.append(kid);
  }
  return node;
};

const SVG_NS = "http://www.w3.org/2000/svg";
function doodle(symbol, className = "doodle") {
  const svg = document.createElementNS(SVG_NS, "svg");
  svg.setAttribute("class", className);
  svg.setAttribute("aria-hidden", "true");
  const use = document.createElementNS(SVG_NS, "use");
  use.setAttribute("href", `#${symbol}`);
  svg.append(use);
  return svg;
}

function button(label, className, onClick) {
  const node = el("button", { type: "button", className, textContent: label });
  if (onClick) node.onclick = guard(onClick);
  return node;
}

let state = { view: "queue", cats: [], email: null, role: null };
let capture = null;
// The recognition model (recognition.js). Admins: a guess on every queue
// session, recorded before the label, and the measurements on Stats.
// Everyone: opt-in guesses in Capture.
let recognition = null;

const isAdmin = () => state.role === "admin";

// Signing in, the API client and the photo-address cache live in web/lib/,
// shared with the member app (milestone E0). What stays here is the desk's
// own: its sign-in screen, and which screen is shown.
onSignedOut(() => showLogin());

// Bumped whenever a different screen is drawn, so a late refresh redraws
// only the screen it was fetched for, and a screen whose data arrives after
// another one was opened does not draw over it (stillShown, below).
let screen = 0;

// For a screen about to draw: true while no other screen has been started
// since it was. Every screen waits for its data first, and the first one
// can take seconds on a weak signal. An admin who tapped Cats while the
// Queue was loading saw Cats, then the Queue's late answer drew over it
// (found by tests/web on 2026-11-11, one run in six).
function stillShown() {
  const shown = screen;
  return () => screen === shown;
}

function cachedGet(path, redraw = render) {
  const shown = screen;
  return sharedCachedGet(path, redraw, () => screen === shown);
}

// --------------------------------------------------------------------------
// Chrome
// --------------------------------------------------------------------------

function toast(message, isError = false, ms = isError ? 7000 : 3500) {
  const node = el("div", {
    className: `toast${isError ? " error" : ""}`,
    textContent: message,
  });
  $("#toasts").append(node);
  setTimeout(() => node.remove(), ms);
}

const guard = (fn) => (...args) =>
  Promise.resolve()
    .then(() => fn(...args))
    .catch((err) => toast(err.message, true));

function showLogin() {
  let note = null;
  try {
    note = sessionStorage.getItem(LOGIN_NOTE_KEY);
    sessionStorage.removeItem(LOGIN_NOTE_KEY);
  } catch {
    /* no note to show */
  }
  // A build of the iPhone app without its sign-in plugin has no way to
  // Google at all. It says so, and offers no button that leads nowhere.
  if (isNative() && !nativeSignIn()) {
    note = "This build of the app cannot sign in. Use the web app for now.";
    $("#login-button").disabled = true;
  }
  $("#login-alert").textContent = note || "";
  $("#login-alert").hidden = !note;
  $("#login").hidden = false;
  $("#app").hidden = true;
}

async function refreshBadge() {
  const { photos } = await cachedGet("/stats");
  const badge = $("#queue-badge");
  badge.hidden = !photos.unlabeled;
  badge.textContent = photos.unlabeled > 99 ? "99+" : photos.unlabeled;
  badge.title = `${photos.unlabeled} unlabeled`;
}

async function refreshCats() {
  state.cats = (await cachedGet("/cats")).cats;
}

function setView(view) {
  if (!VIEWS[view] || (ADMIN_VIEWS.has(view) && !isAdmin())) view = homeView();
  if (state.view === "capture" && view !== "capture") capture?.leave();
  state.view = view;
  for (const tab of document.querySelectorAll(".tab")) {
    const active = tab.dataset.view === view;
    tab.classList.toggle("active", active);
    if (active) tab.setAttribute("aria-current", "page");
    else tab.removeAttribute("aria-current");
  }
  window.scrollTo(0, 0);
  render();
}

const VIEWS = {
  capture: (isCurrent) => capture.render(isCurrent),
  queue: renderQueue,
  cats: renderCats,
  stats: renderStats,
  admins: renderAdmins,
};
const ADMIN_VIEWS = new Set(["queue", "stats", "admins"]);

// Collaborators open the app to photograph a cat; admins to label.
const homeView = () => (isAdmin() ? "queue" : "capture");

// A re-render after an action keeps the current page on screen, dimmed,
// until the new one is ready — no blank flash, no jump to the top.
const render = guard(async function render() {
  screen += 1;
  const main = $("#main");
  if (main.childElementCount) main.classList.add("loading");
  else main.replaceChildren(el("div", { className: "spinner", textContent: "Loading…" }));
  try {
    await VIEWS[state.view](stillShown());
  } finally {
    main.classList.remove("loading");
  }
  if (isAdmin()) refreshBadge().catch(() => {});
});

function sectionHead(title, subtitle, actions = []) {
  return el("div", { className: "section-head" }, [
    el("div", { className: "section-title" }, [
      el("h2", { textContent: title }),
      subtitle ? el("p", { textContent: subtitle }) : null,
    ]),
    actions.length ? el("div", { className: "actions" }, actions) : null,
  ]);
}

function emptyState(cat, title, text) {
  return el("div", { className: "empty" }, [
    doodle(cat, "doodle empty-mark"),
    el("h3", { textContent: title }),
    text ? el("p", { textContent: text }) : null,
  ]);
}

// --------------------------------------------------------------------------
// Dialogs — a themed replacement for prompt()
// --------------------------------------------------------------------------

/**
 * Ask for one or more values. Resolves to {name: value} on OK, null on
 * cancel or Esc. The browser enforces `required`/`pattern` before the form
 * can submit; the API validates again regardless.
 */
function ask({ title, text, fields, ok = "Save" }) {
  const dialog = $("#ask");
  const form = el("form", { method: "dialog", className: "sheet-body" });
  const inputs = fields.map((field) => {
    // A list to choose from (field.options: [[value, label], ...]), several
    // lines (type "textarea"), or one line.
    const input = field.options
      ? el(
          "select",
          { name: field.name, className: "btn btn-select" },
          field.options.map(([value, label]) => el("option", { value, textContent: label })),
        )
      : el(field.type === "textarea" ? "textarea" : "input", {
          name: field.name,
          ...(field.type === "textarea" ? { rows: 4 } : { type: field.type || "text" }),
          value: field.value ?? "",
          placeholder: field.placeholder || "",
          required: !!field.required,
          autocomplete: "off",
        });
    if (field.options) input.value = field.value ?? "";
    if (field.pattern) input.pattern = field.pattern;
    if (field.maxLength) input.maxLength = field.maxLength;
    if (field.type === "number") {
      input.min = 0;
      input.step = 1;
      input.inputMode = "numeric";
    }
    return el("label", { className: "field" }, [
      el("span", { textContent: field.label }),
      input,
      field.hint ? el("small", { textContent: field.hint }) : null,
    ]);
  });

  // Cancel is a plain button, not a submit: Enter in a field submits through
  // the form's *first* submit button, and that has to be OK.
  const cancel = el("button", { type: "button", className: "btn btn-ghost", textContent: "Cancel" });
  cancel.onclick = () => dialog.close();
  form.append(
    el("h3", { textContent: title }),
    text ? el("p", { className: "sheet-text", textContent: text }) : null,
    ...inputs,
    el("div", { className: "sheet-actions" }, [
      cancel,
      el("button", { className: "btn btn-primary", value: "ok", textContent: ok }),
    ]),
  );
  dialog.replaceChildren(form);
  dialog.returnValue = "";
  dialog.showModal();

  return new Promise((resolve) => {
    dialog.onclose = () =>
      resolve(
        dialog.returnValue === "ok"
          ? Object.fromEntries(new FormData(form).entries())
          : null,
      );
  });
}

/**
 * The app's own "are you sure?" — a sheet like ask(), never the browser's
 * bare confirm() box. Resolves true only on the confirming button; Cancel,
 * Esc and a tap on the backdrop all resolve false.
 */
function confirmAction({ title, text, ok, danger = true }) {
  const dialog = $("#ask");
  const form = el("form", { method: "dialog", className: "sheet-body confirm" });
  const cancel = el("button", { type: "button", className: "btn btn-ghost", textContent: "Cancel" });
  cancel.onclick = () => dialog.close();
  form.append(
    el("h3", { textContent: title }),
    text ? el("p", { className: "sheet-text", textContent: text }) : null,
    el("div", { className: "sheet-actions" }, [
      cancel,
      el("button", { className: `btn ${danger ? "btn-danger-solid" : "btn-primary"}`, value: "ok", textContent: ok }),
    ]),
  );
  dialog.replaceChildren(form);
  dialog.returnValue = "";
  dialog.showModal();
  return new Promise((resolve) => {
    dialog.onclose = () => resolve(dialog.returnValue === "ok");
  });
}

// A click on the dimmed backdrop lands on the <dialog> itself, since all of
// its content sits inside .sheet-body.
function closeOnBackdrop(dialog) {
  dialog.addEventListener("click", (event) => {
    if (event.target === dialog) dialog.close();
  });
}

// --------------------------------------------------------------------------
// Queue
// --------------------------------------------------------------------------

async function renderQueue(isCurrent = () => true) {
  const [{ sessions }, { proposals }, { reports }, places] = await Promise.all([
    cachedGet("/queue"),
    // New cats people proposed in the member app (B6). An older API, or
    // the app's table being unreachable, leaves the queue as it was.
    cachedGet("/proposals").catch(() => ({ proposals: [] })),
    // What people reported there (B8b): first, because Apple's rules ask
    // for an answer within a day.
    cachedGet("/reports").catch(() => ({ reports: [] })),
    regionsList().catch(() => []),
    refreshCats(),
  ]);
  if (!isCurrent()) return;
  const main = $("#main");
  // Spread, never passed as null: replaceChildren writes a null as "null".
  const proposed = [
    ...(reports.length ? [reportSection(reports)] : []),
    ...(proposals.length ? [proposalSection(proposals, places)] : []),
  ];

  if (!sessions.length) {
    main.replaceChildren(
      ...proposed,
      sectionHead("Labeling queue"),
      modelStrip(),
      emptyState(
        "cat-fluff",
        "All caught up",
        "Every photo has a cat. New ones land here as the bots receive them.",
      ),
    );
    // Nothing to guess, but the model still learns the labeled cats and
    // shares their vectors — Capture's guesses on every phone depend on it.
    if (recognition) {
      recognition.setNames(state.cats);
      recognition.watchQueue([]);
    }
    return;
  }

  const total = sessions.reduce((n, s) => n + s.photos.length, 0);
  main.replaceChildren(
    ...proposed,
    sectionHead(
      "Labeling queue",
      `${plural(sessions.length, "session")} · ${plural(total, "photo")} · oldest first`,
    ),
    modelStrip(),
    el(
      "div",
      { className: "session-list" },
      sessions.map((s) => sessionCard(s, sessions)),
    ),
  );
  if (recognition) {
    recognition.setNames(state.cats);
    recognition.watchQueue(sessions);
  }
}

// One line on what the model is doing. Its guesses never show here: they
// are revealed only after a session is labeled (openPicker).
function modelStrip() {
  if (!recognition || !isAdmin()) return null;
  const node = el("div", { className: "model-strip", attrs: { role: "status" } });
  const paint = (s) => {
    node.hidden = s.phase === "idle" || s.phase === "unavailable";
    node.dataset.phase = s.phase;
    node.replaceChildren(
      ...[
        el("span", { className: "model-dot", attrs: { "aria-hidden": "true" } }),
        el("span", { className: "model-text", textContent: `Model: ${s.detail}` }),
        s.progress != null ? el("progress", { max: 1, value: s.progress }) : null,
      ].filter(Boolean),
    );
  };
  paint(recognition.state);
  const stop = recognition.onChange((s) => (node.isConnected ? paint(s) : stop()));
  return node;
}

// --------------------------------------------------------------------------
// New cats proposed in the member app (B6)
// --------------------------------------------------------------------------
//
// The desk's minimum until the admin desk is designed (docs/app-plan/,
// R1): each proposal with its photos and what the person said, and the
// three answers. Nothing about the cat is public until one is given.

const COATS = {
  ginger: "Ginger",
  black: "Black",
  white: "White",
  gray: "Gray",
  tabby: "Tabby",
  calico: "Calico",
  tuxedo: "Tuxedo",
};

// What people reported in the member app (B8b), one card per thing, with
// who reported it and why, and the admin's answers. A post that three
// people reported is already hidden; "Put it back" is the answer that it
// was fine.
const REPORT_REASONS = {
  spam: "spam",
  offensive: "offensive",
  harassment: "harassment",
  privacy: "privacy",
  not_cat: "not a cat",
  other: "other",
};

function reportSection(reports) {
  return el("section", { className: "reports" }, [
    sectionHead("Reported", `${plural(reports.length, "thing")} · answer within a day`),
    el("div", { className: "session-list" }, reports.map(reportCard)),
  ]);
}

// A reported case (H6, CA8): what is wrong, the words, the photos, its
// status, who reported the case and how many of their cases were false
// reports. Never hidden by reports; "Leave it", or "False report", which
// closes it as an admin's close does (and counts toward stopping its
// reporter). Never the place: that is the case's page, in the app.
const CASE_KINDS = {
  hurt: "hurt or bleeding",
  limping: "limping",
  eyes: "eyes or nose",
  thin: "very thin",
  still: "not moving",
  kitten: "a kitten alone",
  other: "other",
};
const CASE_STATUS = {
  sent: "nobody has looked yet",
  seen: "seen",
  going: "someone is going",
  closed: "closed",
  deleted: "deleted by its reporter",
};
const CASE_URGENCY = { now: "now", today: "today", wait: "can wait" };

function caseSummary(t) {
  const status = CASE_STATUS[t.status] || t.status || "unknown";
  const ended = t.status === "closed" && t.outcome ? ` (${t.outcome.replace(/_/g, " ")})` : "";
  const kinds = (t.kinds || []).map((k) => CASE_KINDS[k] || k).join(", ");
  return `${kinds || "a cat"} · ${CASE_URGENCY[t.urgency] || t.urgency || ""} · ${status}${ended}`;
}

function caseReporter(t) {
  const who = t.reporter ? `@${t.reporter}` : "a deleted account";
  const count = t.falseReports ? `${plural(t.falseReports, "false report")}` : "no false reports";
  return `Opened by ${who} · ${count}${t.stopped ? " · cases stopped" : ""}`;
}

function reportCard(r) {
  const t = r.target;
  const what =
    t.type === "post"
      ? `Post by @${t.author || "someone"}${t.cat ? ` of ${t.cat}` : ""}`
      : t.type === "name"
        ? `The name “${t.name}”${t.cat ? ` for ${t.cat}` : ""}`
        : t.type === "case"
          ? "A case: a cat that needs help"
          : `${t.type === "avatar" ? "Profile photo of" : "Person"} @${t.username || "someone"}`;
  const hiddenByReports = t.type === "post" && t.status === "hidden" && t.hiddenReason === "reports";
  const answer = (action, done) => async () => {
    await post(`/reports/${r.reportId}/resolve`, { action });
    toast(done);
    render();
  };
  const careful = (action, done, title, text, ok) => async () => {
    if (!(await confirmAction({ title, text, ok }))) return;
    await answer(action, done)();
  };

  const actions = [button(hiddenByReports ? "Put it back" : "Leave it", "btn", answer("dismiss", hiddenByReports ? "Post put back" : "Reports closed"))];
  if (t.type === "post" && !t.gone && t.status !== "removed") {
    if (t.status === "visible") actions.push(button("Hide post", "btn", answer("hide", "Post hidden")));
    actions.push(
      button(
        "Remove post",
        "btn btn-danger",
        careful("remove", "Post removed", "Remove this post?", "It leaves the app for everyone, its author included, and cannot be put back.", "Remove post"),
      ),
    );
  }
  if ((t.type === "user" || t.type === "avatar") && !t.gone && t.status === "active") {
    actions.push(
      button(
        "Ban",
        "btn btn-danger",
        careful(
          "ban",
          `@${t.username} is banned`,
          `Ban @${t.username}?`,
          "They can write nothing more in the app or in Capture, and nobody sees their posts or their page, until you unban them on the People screen.",
          "Ban",
        ),
      ),
    );
  }
  if (t.type === "case" && ["sent", "seen", "going"].includes(t.status)) {
    actions.push(
      button(
        "False report",
        "btn btn-danger",
        careful(
          "remove",
          "Case closed as a false report",
          "Close this case as a false report?",
          "It closes for everyone, its reporter is told it closed, and it counts toward stopping their cases: the second false report stops them until you lift it on the People screen.",
          "Close as false report",
        ),
      ),
    );
  }
  if (t.type === "name" && !t.gone && t.status !== "removed") {
    actions.push(
      button(
        "Remove name",
        "btn btn-danger",
        careful("remove", "Name removed", `Remove “${t.name}” from the poll?`, "Its votes go with it, and nobody can suggest this name for this cat again.", "Remove name"),
      ),
    );
  }

  return el("article", { className: "card session report", attrs: { "data-report": r.reportId } }, [
    el("header", { className: "card-head" }, [
      el("div", { className: "card-title", textContent: what }),
      el("div", { className: "meta", textContent: `${people(r.people)} reported it · since ${fmtDate(r.since)}` }),
      hiddenByReports ? el("span", { className: "tag", textContent: "hidden until you decide" }) : null,
      t.gone ? el("span", { className: "tag", textContent: "no longer there" }) : null,
    ]),
    t.type === "case" ? el("p", { className: "report-case", textContent: caseSummary(t) }) : null,
    t.type === "case" ? el("p", { className: "report-case", textContent: caseReporter(t) }) : null,
    (t.type === "post" || t.type === "case") && t.text ? el("p", { className: "report-text", textContent: t.text }) : null,
    // The pictures alone: the queue's thumbnails carry "Delete photo", which
    // takes a photo out of the dataset, and that is not what is asked here.
    (t.type === "post" || t.type === "case") && t.photos?.length
      ? el(
          "div",
          { className: "grid" },
          t.photos.map((photo) => el("div", { className: "thumb" }, [el("img", { src: photo.thumbUrl, alt: "", loading: "lazy" })])),
        )
      : null,
    el(
      "ul",
      { className: "report-list" },
      r.reports.map((one) =>
        el("li", {}, [
          el("strong", { textContent: `@${one.reporter || "someone"}` }),
          el("span", { textContent: `: ${REPORT_REASONS[one.reason] || one.reason}${one.note ? ` · “${one.note}”` : ""}` }),
        ]),
      ),
    ),
    el("footer", { className: "card-actions" }, actions),
  ]);
}

function proposalSection(proposals, places) {
  if (!proposals?.length) return null;
  return el("section", { className: "proposals" }, [
    sectionHead("New cats proposed", `${plural(proposals.length, "proposal")} · oldest first`),
    el("div", { className: "session-list" }, proposals.map((p) => proposalCard(p, places))),
  ]);
}

function proposalCard(p, places) {
  const place = places.find((r) => r.id === p.regionId)?.names?.en;
  const said = [
    p.nameIdea ? `“${p.nameIdea}”` : "no name idea",
    COATS[p.coat],
    place ? `near ${place}` : p.regionId === "elsewhere" ? "somewhere else" : null,
    p.traits.length ? p.traits.join(", ") : null,
  ]
    .filter(Boolean)
    .join(" · ");

  const approve = button("Add as a new cat", "btn btn-primary", async () => {
    const answer = await ask({
      title: "Add a new cat",
      text:
        "Its name, as everyone will see it until a poll names it. The encounter is labeled with it." +
        (p.about ? " What they wrote about it becomes the cat's description, which you can change on the cat." : ""),
      fields: [{ name: "name", label: "Name", value: p.nameIdea, required: true, maxLength: 80 }],
      ok: "Add cat",
    });
    if (!answer) return;
    await post(`/proposals/${p.proposalId}/approve`, { name: answer.name.trim() });
    toast(`${answer.name.trim()} added`);
    render();
  });
  const merge = button("It's a cat we know…", "btn", async () => {
    const answer = await ask({
      title: "Which cat is it?",
      text: "The encounter is labeled with that cat, and the person's post goes out under it.",
      fields: [
        {
          name: "catId",
          label: "Cat",
          options: state.cats.map((c) => [c.catId, c.name]),
          value: state.cats[0]?.catId,
        },
      ],
      ok: "That's the cat",
    });
    if (!answer) return;
    await post(`/proposals/${p.proposalId}/merge`, { catId: answer.catId });
    toast("Merged into a known cat");
    render();
  });
  const reject = button("Not a new cat", "btn btn-danger", async () => {
    const ok = await confirmAction({
      title: "Turn this proposal down?",
      text: "No cat is added and its post is never published. The encounter stays in the queue, to label or delete there.",
      ok: "Turn down",
    });
    if (!ok) return;
    await post(`/proposals/${p.proposalId}/reject`);
    toast("Proposal turned down");
    render();
  });

  return el("article", { className: "card session proposal", attrs: { "data-proposal": p.proposalId } }, [
    el("header", { className: "card-head" }, [
      el("div", { className: "card-title", textContent: `New cat from @${p.proposer.username || "someone"}` }),
      el("div", { className: "meta", textContent: said }),
      // "About", in the person's own words (optional): the new cat's
      // description if it is added, so it is read here first.
      p.about ? el("blockquote", { className: "proposal-about", textContent: p.about }) : null,
      el("div", { className: "meta", textContent: fmtDate(p.createdAt) }),
    ]),
    el("div", { className: "grid" }, p.photos.map((photo) => thumb(photo, p.photos))),
    el("footer", { className: "card-actions" }, [approve, merge, reject]),
  ]);
}

function sessionCard({ session, photos }, allSessions) {
  const sessionId = session.sessionId;

  const assign = button("Who is this?", "btn btn-primary", () =>
    openPicker({ session, photos }),
  );

  const merge = el("select", { className: "btn btn-select", attrs: { "aria-label": "Merge into another session" } });
  merge.append(el("option", { value: "", textContent: "Merge into…" }));
  for (const other of allSessions) {
    if (other.session.sessionId === sessionId) continue;
    merge.append(
      el("option", {
        value: other.session.sessionId,
        textContent: `${fmtDate(other.session.startedAt)} · ${plural(other.photos.length, "photo")}`,
      }),
    );
  }
  merge.disabled = allSessions.length < 2;
  merge.onchange = guard(async () => {
    if (!merge.value) return;
    const targetSessionId = merge.value;
    merge.value = "";
    const target = allSessions.find((other) => other.session.sessionId === targetSessionId);
    const ok = await confirmAction({
      title: "Merge these sessions?",
      text:
        `All ${plural(photos.length, "photo")} move into the session from ` +
        `${fmtDate(target?.session.startedAt)}. Do this when both are the same cat.`,
      ok: "Merge",
      danger: false,
    });
    if (!ok) return;
    await post("/sessions/merge", { sourceSessionId: sessionId, targetSessionId });
    toast("Sessions merged");
    render();
  });

  const remove = button("Delete", "btn btn-danger", async () => {
    const ok = await confirmAction({
      title: `Delete ${plural(photos.length, "photo")}?`,
      text: "The whole session is removed from storage for good. This cannot be undone.",
      ok: "Delete for good",
    });
    if (!ok) return;
    await post(`/sessions/${sessionId}/reject`);
    toast(`Deleted ${plural(photos.length, "photo")}`);
    render();
  });

  const facts = [
    plural(photos.length, "photo"),
    `via ${channelName(session.channel)}`,
    session.channel === "app" ? null : session.explicit ? "opened with New cat" : null,
  ]
    .filter(Boolean)
    .join(" · ");

  return el("article", { className: "card session" }, [
    el("header", { className: "card-head" }, [
      el("div", { className: "card-title", textContent: fmtDate(session.startedAt) || "Unknown date" }),
      el("div", { className: "meta", textContent: facts }),
      locationLink(session),
      el("div", { className: "meta mono session-id", textContent: sessionId }),
    ]),
    modelGuess(sessionId, () => openPicker({ session, photos })),
    el("div", { className: "grid" }, photos.map((p) => thumb(p, photos))),
    el("footer", { className: "card-actions" }, [assign, merge, remove]),
  ]);
}

const GUESSES_SHOWN = 3;

// The model's top three for a session, in plain sight on its card. It
// redraws itself as the model gets to this session. Tapping a guess opens
// the picker, where one more tap labels — a guess is never a label by
// itself.
function modelGuess(sessionId, open) {
  if (!recognition || !isAdmin()) return null;
  const node = el("section", { className: "model-guess", attrs: { "aria-live": "polite" } });
  const draw = () => {
    const st = recognition.state;
    const guess = recognition.guessOf(sessionId);
    node.hidden = st.phase === "idle" || st.phase === "unavailable" || guess.status === "none";
    if (node.hidden) return node.replaceChildren();
    node.dataset.status = guess.status;
    if (guess.status === "skipped") {
      return node.replaceChildren(el("p", { className: "model-guess-note", textContent: `Model: ${guess.reason}` }));
    }
    if (guess.status === "waiting") {
      const text = guess.now
        ? "Model is looking at these photos…"
        : st.phase === "guessing"
          ? "Model will guess this one shortly…"
          : `Model is getting ready: ${st.detail}`;
      return node.replaceChildren(el("p", { className: "model-guess-note", textContent: text }));
    }
    node.replaceChildren(
      el("h4", { className: "model-guess-title", textContent: "Model's guess" }),
      el("div", { className: "model-guess-picks" }, guessTiles(guess.ranked, (cat) => open(cat))),
    );
  };
  draw();
  const stop = recognition.onChange(() => (node.isConnected ? draw() : stop()));
  return node;
}

// Shared by the card and the picker: rank, cover, name, similarity.
function guessTiles(ranked, onPick, className = "model-pick") {
  const byId = new Map(state.cats.map((c) => [c.catId, c]));
  return ranked
    .filter((r) => byId.has(r.catId))
    .slice(0, GUESSES_SHOWN)
    .map((r, i) => {
      const cat = byId.get(r.catId);
      const tile = el("button", { type: "button", className: `${className}${i === 0 ? " first" : ""}` }, [
        el("span", { className: "model-rank", textContent: `#${i + 1}` }),
        // Not lazy: three small covers, and they are the point of the panel.
        cat.coverUrl
          ? el("img", { src: cat.coverUrl, alt: "" })
          : el("span", { className: "pick-cover-empty" }, [doodle("cat-grump")]),
        el("span", { className: "pick-name", textContent: cat.name }),
        // Cosine similarity, not a probability: comparable between cats of
        // one session, not a promise.
        el("span", { className: "pick-count", textContent: `similarity ${r.score.toFixed(2)}` }),
      ]);
      tile.title = `${cat.name} · cosine similarity ${r.score.toFixed(3)}`;
      tile.onclick = () => onPick(cat);
      return tile;
    });
}

// The pin the submitter sent from the bot, already rounded to ~100 m. Two
// sessions pinned to the same spot are a hint they're the same cat.
function locationLink(session) {
  if (session.coarseLat == null || session.coarseLon == null) return null;
  const { coarseLat: lat, coarseLon: lon } = session;
  return el("a", {
    className: "meta place",
    href: `https://www.openstreetmap.org/?mlat=${lat}&mlon=${lon}#map=18/${lat}/${lon}`,
    target: "_blank",
    rel: "noopener",
    textContent: `📍 ${lat}, ${lon}${locationNote(session)}`,
  });
}

const confirmDeletePhoto = () =>
  confirmAction({
    title: "Delete this photo?",
    text: "It is removed from storage for good. This cannot be undone.",
    ok: "Delete for good",
  });

function locationNote(session) {
  if (session.locationSource === "map") return " · picked on map";
  if (session.locationSource === "app-gps") {
    return session.locationAccuracyM != null ? ` · phone GPS ±${session.locationAccuracyM} m` : " · phone GPS";
  }
  return "";
}

function thumb(photo, list) {
  const isVideo = photo.mediaType === "video";
  const media = isVideo
    ? el("video", { src: photo.videoUrl, muted: true, preload: "metadata", playsInline: true })
    : el("img", { src: photo.thumbUrl, alt: "", loading: "lazy" });
  const node = el("div", { className: "thumb" }, [media]);

  const flags = [
    isVideo ? "▶ video" : null,
    photo.nearDuplicateOf ? "near-dup" : null,
    photo.status === "duplicate" ? "duplicate" : null,
  ].filter(Boolean);
  for (const flag of flags) node.append(el("span", { className: "flag", textContent: flag }));

  const kill = el("button", {
    type: "button",
    className: "kill",
    textContent: "✕",
    title: "Delete photo",
    attrs: { "aria-label": "Delete photo" },
  });
  kill.onclick = guard(async (event) => {
    event.stopPropagation();
    if (!(await confirmDeletePhoto())) return;
    await post(`/photos/${photo.photoId}/reject`);
    toast("Photo deleted");
    render();
  });
  if (isAdmin()) node.append(kill);

  node.onclick = () => openLightbox(photo, list);
  return node;
}

// --------------------------------------------------------------------------
// Cat picker — you recognise the cat, not the name
// --------------------------------------------------------------------------

function openPicker({ session, photos }) {
  const dialog = $("#picker");
  const sessionId = session.sessionId;

  // The session's own photos stay in view while choosing, so the comparison
  // is photo-to-photo rather than photo-to-memory.
  const preview = el(
    "div",
    { className: "picker-preview" },
    photos
      .filter((p) => p.thumbUrl)
      .slice(0, 8)
      .map((p) => el("img", { src: p.thumbUrl, alt: "" })),
  );
  const search = el("input", {
    type: "search",
    className: "picker-search",
    placeholder: "Find a cat, or type a new name",
    autocomplete: "off",
    enterKeyHint: "done",
  });
  const grid = el("div", { className: "picker-grid" });

  recognition?.prioritize(sessionId);

  // After the label: how the model did, said long enough to read.
  const revealGuess = (cat, isNew) => {
    if (!recognition) return;
    const line = recognition.reveal(sessionId, isNew ? null : cat.catId, cat.name);
    if (line) toast(line, false, 9000);
    recognition.learn(sessionId, cat.catId);
  };

  const assignTo = guard(async (cat) => {
    dialog.close();
    await post(`/sessions/${sessionId}/assign`, { catId: cat.catId });
    toast(`${plural(photos.length, "photo")} → ${cat.name}`);
    revealGuess(cat, false);
    render();
  });

  const createAndAssign = guard(async (name) => {
    dialog.close();
    const cat = await post("/cats", { name });
    await post(`/sessions/${sessionId}/assign`, { catId: cat.catId });
    toast(`New cat “${cat.name}” · ${plural(photos.length, "photo")} labeled`);
    revealGuess(cat, true);
    render();
  });

  function draw() {
    const query = search.value.trim();
    const needle = query.toLowerCase();
    const tiles = state.cats
      .filter((cat) => cat.name.toLowerCase().includes(needle))
      .sort(byName)
      .map((cat) => {
        const tile = el("button", { type: "button", className: "pick" }, [
          cat.coverUrl
            ? el("img", { src: cat.coverUrl, alt: "", loading: "lazy" })
            : el("span", { className: "pick-cover-empty" }, [doodle("cat-grump")]),
          el("span", { className: "pick-name", textContent: cat.name }),
          el("span", { className: "pick-count", textContent: plural(cat.photoCount || 0, "photo") }),
        ]);
        tile.onclick = () => assignTo(cat);
        return tile;
      });

    if (query && !state.cats.some((cat) => cat.name.toLowerCase() === needle)) {
      const make = el("button", { type: "button", className: "pick pick-new" }, [
        el("span", { className: "pick-plus", textContent: "+" }),
        el("span", { className: "pick-name", textContent: `“${query}”` }),
        el("span", { className: "pick-count", textContent: "new cat" }),
      ]);
      make.onclick = () => createAndAssign(query);
      tiles.push(make);
    }

    grid.replaceChildren(
      ...(tiles.length
        ? tiles
        : [el("p", { className: "picker-hint", textContent: "No cats yet — type a name to create the first one." })]),
    );
  }

  // The model's three, above the full list: one tap labels, like any tile.
  const pickerGuess = el("div", { className: "picker-guess", attrs: { "aria-live": "polite" } });
  function drawGuess() {
    const guess = recognition && isAdmin() ? recognition.guessOf(sessionId) : { status: "none" };
    pickerGuess.hidden = guess.status === "none";
    if (guess.status === "ready") {
      pickerGuess.replaceChildren(
        el("h4", { className: "model-guess-title", textContent: "Model's guess" }),
        el("div", { className: "model-guess-picks" }, guessTiles(guess.ranked, assignTo, "pick model-pick")),
      );
    } else if (guess.status === "waiting") {
      pickerGuess.replaceChildren(
        el("p", { className: "model-guess-note", textContent: "Model is looking at these photos — its guess appears here." }),
      );
    } else if (guess.status === "skipped") {
      pickerGuess.replaceChildren(el("p", { className: "model-guess-note", textContent: `Model: ${guess.reason}` }));
    } else {
      pickerGuess.replaceChildren();
    }
  }
  const stopGuess = recognition?.onChange(() => drawGuess());
  dialog.addEventListener("close", () => stopGuess?.(), { once: true });

  search.oninput = draw;
  search.onkeydown = (event) => {
    if (event.key !== "Enter") return;
    event.preventDefault();
    const choices = grid.querySelectorAll(".pick");
    if (choices.length === 1) choices[0].click();
  };

  const close = el("button", {
    type: "button",
    className: "btn btn-ghost btn-icon",
    textContent: "✕",
    attrs: { "aria-label": "Close" },
  });
  close.onclick = () => dialog.close();

  dialog.replaceChildren(
    el("div", { className: "sheet-body picker" }, [
      el("div", { className: "sheet-head" }, [
        el("div", {}, [
          el("h3", { textContent: "Who is this?" }),
          el("p", {
            className: "sheet-text",
            textContent: `${plural(photos.length, "photo")} from ${fmtDate(session.startedAt)}`,
          }),
        ]),
        close,
      ]),
      preview,
      pickerGuess,
      search,
      grid,
    ]),
  );
  draw();
  drawGuess();
  dialog.showModal();
  // On a phone, focusing the field would throw the keyboard over the cats.
  if (matchMedia("(hover: hover)").matches) search.focus();
}

// --------------------------------------------------------------------------
// Cats
// --------------------------------------------------------------------------

async function renderCats(isCurrent = () => true) {
  await refreshCats();
  if (!isCurrent()) return;
  const main = $("#main");

  const create = button("+ New cat", "btn btn-primary", async () => {
    const answer = await ask({
      title: "New cat",
      fields: [{ name: "name", label: "Name", required: true, maxLength: 80 }],
      ok: "Create",
    });
    if (!answer) return;
    await post("/cats", { name: answer.name.trim() });
    toast(`Created “${answer.name.trim()}”`);
    render();
  });

  const head = sectionHead("Cats", plural(state.cats.length, "cat") + " known", isAdmin() ? [create] : []);

  if (!state.cats.length) {
    main.replaceChildren(
      head,
      emptyState("cat-grump", "No cats yet", "Label a session in the queue to create the first one."),
    );
    return;
  }

  const filter = el("input", {
    type: "search",
    className: "filter",
    placeholder: "Filter by name",
    autocomplete: "off",
    attrs: { "aria-label": "Filter cats by name" },
  });
  const grid = el("div", { className: "cat-grid" });

  const cards = [...state.cats].sort(byName).map((cat) => {
    // A name alone is unnavigable once there are fifty of them — you
    // recognise the cat, not the string.
    const cover = cat.coverUrl
      ? el("img", { src: cat.coverUrl, alt: "", loading: "lazy" })
      : el("div", { className: "cat-cover-empty" }, [doodle("cat-grump")]);
    const card = el("button", { type: "button", className: "cat-card" }, [
      el("div", { className: "cat-cover" }, [cover]),
      el("span", { className: "cat-name", textContent: cat.name }),
      el("span", { className: "meta", textContent: plural(cat.photoCount || 0, "photo") }),
    ]);
    card.dataset.name = cat.name.toLowerCase();
    card.onclick = guard(() => openCat(cat.catId));
    return card;
  });
  grid.append(...cards);

  filter.oninput = () => {
    const needle = filter.value.trim().toLowerCase();
    for (const card of cards) card.hidden = !card.dataset.name.includes(needle);
  };

  main.replaceChildren(head, filter, grid);
}

// The campus places (web/regions.json, the same file the API reads).
let regionsCache = null;
async function regionsList() {
  if (!regionsCache) {
    const res = await fetch("/regions.json", { cache: "no-cache" });
    regionsCache = res.ok ? (await res.json()).regions : [];
  }
  return regionsCache;
}

async function openCat(catId, { redrawn = false } = {}) {
  screen += 1;
  const isCurrent = stillShown();
  const { cat, photos } = await cachedGet(`/cats/${catId}`, guard(() => openCat(catId, { redrawn: true })));
  if (!isCurrent()) return;

  const rename = button("Rename", "btn", async () => {
    const answer = await ask({
      title: "Rename cat",
      fields: [{ name: "name", label: "Name", value: cat.name, required: true, maxLength: 80 }],
    });
    const name = answer?.name.trim();
    if (!name || name === cat.name) return;
    await patch(`/cats/${catId}`, { name });
    toast("Renamed");
    openCat(catId);
  });

  // What every user sees on the cat's page in the app (docs/app-plan/, B2):
  // a short description and where it usually is. Public, unlike notes.
  const publicInfo = button("Public info", "btn", async () => {
    const places = await regionsList();
    const answer = await ask({
      title: `${cat.name}, as users see it`,
      text: "Shown to everyone who uses the app.",
      fields: [
        { name: "bio", label: "Description", type: "textarea", value: cat.bio || "", maxLength: 280 },
        {
          name: "usualRegionId",
          label: "Usually near",
          value: cat.usualRegionId || "",
          options: [["", "Not set"], ...places.map((r) => [r.id, r.names.en])],
        },
      ],
    });
    if (!answer) return;
    await patch(`/cats/${catId}`, { bio: answer.bio, usualRegionId: answer.usualRegionId || null });
    toast("Saved");
    openCat(catId);
  });

  const remove = button("Delete cat", "btn btn-danger", async () => {
    const ok = await confirmAction({
      title: `Delete “${cat.name}”?`,
      text: photos.length
        ? `${plural(photos.length, "photo")} still belong to this cat — the delete will be refused until they are moved or unassigned.`
        : "The cat has no photos left, so only its name goes.",
      ok: "Delete cat",
    });
    if (!ok) return;
    await api(`/cats/${catId}`, { method: "DELETE" });
    toast("Cat deleted");
    setView("cats");
  });

  const back = button("← All cats", "btn btn-ghost back", () => setView("cats"));

  // The cat's name poll in the app, where the app is open (B4b). Its own
  // request: the page stands without it.
  const poll = el("div", { className: "name-poll" });
  if (isAdmin() && state.social) {
    api(`/cats/${catId}/names`)
      .then((answer) => isCurrent() && drawNamePoll(poll, cat, answer))
      .catch(() => {});
  }

  // And its feedings, as people logged them in the app (B7c).
  const feedings = el("div", { className: "cat-feedings" });
  if (isAdmin() && state.social) {
    api(`/cats/${catId}/feedings`)
      .then((answer) => isCurrent() && drawFeedings(feedings, answer))
      .catch(() => {});
  }

  if (!redrawn) window.scrollTo(0, 0);
  $("#main").replaceChildren(
    back,
    sectionHead(cat.name, plural(photos.length, "photo"), isAdmin() ? [rename, publicInfo, remove] : []),
    poll,
    feedings,
    photos.length
      ? el("div", { className: "card" }, [
          el("div", { className: "grid" }, photos.map((p) => thumb(p, photos))),
        ])
      : emptyState("cat-calico", "No photos left", "Every photo of this cat was deleted or moved."),
  );
}

// What the app calls the cat and why, every name people suggested, and an
// admin's two answers to one that should not be there: remove it from the
// poll, or lock the name the app shows (docs/app-plan/, D6). Each answer
// comes back with the poll as it now is, and the panel is drawn again.
function drawNamePoll(holder, cat, poll) {
  const redraw = (answer) => drawNamePoll(holder, cat, answer);
  const shown = poll.shown ? `“${poll.shown}”` : "no name";
  const why = {
    locked: `The app shows ${shown}: locked by ${poll.lockedBy || "an admin"}. People still vote, and it changes nothing until the lock is lifted.`,
    poll: `The app shows ${shown}: it leads the poll.`,
    admin: `The app shows ${shown}, the name given here. No suggestion has a vote.`,
    none: "The app shows no name for this cat yet.",
  }[poll.source];

  const lock = button(poll.locked ? "Change" : "Lock the name", "btn btn-sm", async () => {
    const answer = await ask({
      title: "Lock the name the app shows",
      text: "Everyone sees this name, whatever the poll says, until you unlock it.",
      fields: [{ name: "name", label: "Name", value: poll.shown || cat.name, required: true, maxLength: 80 }],
      ok: "Lock",
    });
    const name = answer?.name.trim();
    if (!name) return;
    redraw(await post(`/cats/${poll.catId}/name-lock`, { name }));
    toast(`The app now shows “${name}”`);
  });
  const unlock = button("Unlock", "btn btn-sm", async () => {
    redraw(await post(`/cats/${poll.catId}/name-lock`, { name: null }));
    toast("The poll names the cat again");
  });

  const inPoll = poll.options.filter((o) => o.status === "live" || o.status === "pending");
  const removed = poll.options.filter((o) => o.status === "removed");
  const rows = inPoll.map((o) =>
    el("div", { className: "row poll-name", attrs: { "data-name": o.nameKey } }, [
      el("span", { className: "row-main" }, [
        el("strong", { textContent: o.name }),
        o.suggestedBy ? el("span", { className: "muted small", textContent: `by @${o.suggestedBy}` }) : null,
      ]),
      o.leading ? el("span", { className: "tag good", textContent: "leading" }) : null,
      o.status === "pending" ? el("span", { className: "tag", textContent: "being checked" }) : null,
      el("span", { className: "muted small", textContent: plural(o.votes, "vote") }),
      button("Remove", "btn btn-sm btn-danger", async () => {
        const ok = await confirmAction({
          title: `Remove “${o.name}” from the poll?`,
          text: `Its ${plural(o.votes, "vote")} ${o.votes === 1 ? "goes" : "go"} with it, and nobody can suggest this name for this cat again.`,
          ok: "Remove name",
        });
        if (!ok) return;
        redraw(await post(`/cats/${poll.catId}/names/remove`, { nameKey: o.nameKey }));
        toast(`“${o.name}” removed`);
      }),
    ]),
  );

  holder.replaceChildren(
    panel("Name poll", why, poll.locked ? [lock, unlock] : [lock], [
      ...(rows.length ? rows : [el("p", { className: "muted small poll-none", textContent: "Nobody has suggested a name yet." })]),
      removed.length
        ? el("p", { className: "muted small poll-removed", textContent: `Removed: ${removed.map((o) => o.name).join(", ")}` })
        : null,
    ]),
  );
}

// The cat's latest feedings, newest first, and an admin's answer to one
// that was wrong: remove it. The app's "last fed" is then the newest that
// still stands. Nothing is drawn for a cat nobody has fed.
function drawFeedings(holder, answer) {
  if (!answer.feedings.length) return holder.replaceChildren();
  const rows = answer.feedings.map((f) =>
    el("div", { className: "row feeding", attrs: { "data-feeding": f.feedingId } }, [
      el("span", { className: "row-main" }, [
        el("strong", { textContent: fmtDate(f.at) }),
        el("span", {
          className: "muted small",
          textContent: [f.by ? `by @${f.by}` : "by someone who left", f.spotId ? `at ${f.spotId}` : null].filter(Boolean).join(" · "),
        }),
      ]),
      f.removed
        ? el("span", { className: "tag", textContent: "removed" })
        : button("Remove", "btn btn-sm btn-danger", async () => {
            const ok = await confirmAction({
              title: "Remove this feeding?",
              text: "It no longer counts for the cat's “last fed”, and the points it earned are taken back.",
              ok: "Remove feeding",
            });
            if (!ok) return;
            drawFeedings(holder, await post(`/cats/${answer.catId}/feedings/${f.feedingId}/remove`));
            toast("Feeding removed");
          }),
    ]),
  );
  const last = answer.lastFedAt ? `The app shows “last fed” as ${fmtDate(answer.lastFedAt)}.` : "The app shows no feeding for this cat.";
  holder.replaceChildren(panel("Feedings", `${last} Logged by people in the app, newest first.`, [], rows));
}

// --------------------------------------------------------------------------
// Stats
// --------------------------------------------------------------------------

// Sources the landing page can name on its own. A tracked link registered in
// the admin tool always wins over these.
const SOURCE_NAMES = {
  direct: ["Website, no source", "Typed the address, a bookmark, or an app that hides its links"],
  none: ["Bot, no tracked link", "Started the bot by name — or before tracking began"],
  referral: ["Other websites", "Linked from a site we don't know by name"],
  telegram: ["Telegram", "A link shared in a Telegram chat or channel"],
  whatsapp: ["WhatsApp", "A link shared in a WhatsApp chat"],
  instagram: ["Instagram", null],
  facebook: ["Facebook", null],
  google: ["Google", "Search results"],
  poster: ["Poster QR code", "The printed recruitment poster"],
};
// Slugs the page derives from the referrer or that mean "no link" — there is
// no tracked URL to hand out for these.
const UNLINKABLE = new Set(["direct", "none", "referral", "telegram", "whatsapp", "instagram", "facebook", "google"]);

const sourceName = (row) => row.link?.label || SOURCE_NAMES[row.referral]?.[0] || row.referral;

async function renderStats(isCurrent = () => true) {
  const [data, guesses] = await Promise.all([
    cachedGet("/insights"),
    cachedGet("/recognition/predictions").catch(() => null),
    refreshCats(),
  ]);
  if (!isCurrent()) return;
  const s = data.summary;

  const refresh = button("Refresh", "btn btn-sm", () => {
    forgetResponses();
    render();
  });
  $("#main").replaceChildren(
    sectionHead("Stats", `Updated ${fmtTime(data.generatedAt)} · days in Israel time`, [refresh]),
    statTiles(s, data.evalMinSessions),
    guesses ? recognitionPanel(guesses.predictions, guesses.picks) : null,
    sourcesPanel(data.referrals),
    activityPanel(data.daily),
    el("div", { className: "panel-row" }, [
      contributorsPanel(data.contributors, data.channels, s),
      healthPanel(s, data.stalled),
    ]),
    datasetPanel(data.cats, s, data.evalMinSessions),
  );
}

function panel(title, intro, actions, body) {
  return el("section", { className: "card panel" }, [
    el("header", { className: "panel-head" }, [
      el("div", {}, [
        el("h3", { textContent: title }),
        intro ? el("p", { textContent: intro }) : null,
      ]),
      actions?.length ? el("div", { className: "actions" }, actions) : null,
    ]),
    ...[].concat(body),
  ]);
}

function statTile({ label, value, delta, gauge, note }) {
  return el("div", { className: "stat" }, [
    el("div", { className: "stat-label", textContent: label }),
    el("div", { className: "stat-value", textContent: value }),
    delta || null,
    gauge || null,
    note ? el("div", { className: "stat-note", textContent: note }) : null,
  ]);
}

// "▲ 12 this week · 4 the week before" — the arrow and its colour say which
// way it moved, the words say by how much; neither relies on the other.
function weekTrend(thisWeek, lastWeek, noun) {
  const dir = thisWeek > lastWeek ? "up" : thisWeek < lastWeek ? "down" : "flat";
  const arrow = { up: "▲", down: "▼", flat: "■" }[dir];
  return el("div", { className: `stat-delta ${dir}` }, [
    el("span", { className: "arrow", textContent: arrow, attrs: { "aria-hidden": "true" } }),
    `${formatNumber(thisWeek)} ${noun} this week · ${formatNumber(lastWeek)} the week before`,
  ]);
}

function statTiles(s, minSessions) {
  const labeledShare = s.media ? Math.round((s.labeled / s.media) * 100) : 0;
  const waiting = s.people - s.contributors;
  return el("div", { className: "stats-grid" }, [
    statTile({
      label: "Photos & videos",
      value: formatNumber(s.media),
      delta: weekTrend(s.mediaThisWeek, s.mediaLastWeek, "new"),
      note: `${plural(s.videos, "video")} · ${plural(s.duplicates, "duplicate")} skipped`,
    }),
    statTile({
      label: "Contributors",
      value: formatNumber(s.contributors),
      note:
        `${formatNumber(s.newContributorsThisWeek)} new this week · ` +
        `${formatNumber(s.returningContributors)} came back another day` +
        (waiting > 0 ? ` · ${formatNumber(waiting)} started the bot, no photos yet` : ""),
    }),
    statTile({
      label: "Landing page visitors",
      value: formatNumber(s.visitorsThisWeek),
      delta: weekTrend(s.visitorsThisWeek, s.visitorsLastWeek, "visitors"),
      note: `${formatNumber(s.botClicksThisWeek)} pressed “send a photo” this week`,
    }),
    statTile({
      label: "Labeled",
      value: `${labeledShare}%`,
      gauge: meter(s.labeled, s.media),
      note: `${plural(s.unlabeled, "photo")} waiting in the queue`,
    }),
    statTile({
      label: "Cats ready to evaluate",
      value: `${formatNumber(s.catsReady)} of ${formatNumber(s.cats)}`,
      gauge: meter(s.catsReady, s.cats),
      note: `photos from ${minSessions}+ separate encounters`,
    }),
  ]);
}

// ---- where people come from ----

function sourcesPanel(referrals) {
  const add = button("+ Tracked link", "btn btn-sm btn-primary", () => addLink());
  return panel(
    "Where people come from",
    "Each source from first click to first photo, since tracking began. " +
      "A browser counts as one visitor per day; from the bot on, these are people.",
    [add],
    referrals.length
      ? el("div", { className: "sources" }, referrals.map(sourceRow))
      : el("p", {
          className: "muted",
          textContent: "Nothing yet. Visits appear here once the landing page has been opened.",
        }),
  );
}

function sourceRow(row) {
  const description = row.link
    ? `?src=${row.referral}`
    : SOURCE_NAMES[row.referral]?.[1] || `?src=${row.referral}`;

  const figures = [
    ["Visitors", row.referral === "none" ? null : row.visitors],
    ["Started bot", row.people],
    ["Sent photos", row.contributors],
    ["Photos", row.media],
  ];

  const summary = el("summary", { className: "source-summary" }, [
    el("div", { className: "source-name" }, [
      el("b", { textContent: sourceName(row) }),
      el("small", { textContent: description }),
    ]),
    el(
      "dl",
      { className: "source-figures" },
      figures.map(([label, value]) =>
        el("div", {}, [
          el("dt", { textContent: label }),
          el("dd", { textContent: value == null ? "—" : formatNumber(value) }),
        ]),
      ),
    ),
  ]);

  return el("details", { className: "source" }, [
    summary,
    el("div", { className: "source-body" }, [
      funnel(funnelSteps(row)),
      trackedLinks(row),
      sourceActions(row),
    ]),
  ]);
}

function funnelSteps(row) {
  const link = row.link || {};
  const steps = [];
  if (link.partnerViews != null) steps.push({ label: "Saw the ad", value: link.partnerViews, partner: true });
  if (link.partnerPlays != null) steps.push({ label: "Played", value: link.partnerPlays, partner: true });
  if (link.partnerClicks != null)
    steps.push({ label: "Clicked through", value: link.partnerClicks, partner: true });
  if (row.referral !== "none") {
    steps.push({ label: "Landed on the site", value: row.visitors });
    steps.push({ label: "Pressed “send a photo”", value: row.botClicks });
  }
  steps.push({ label: "Started the bot", value: row.people });
  steps.push({ label: "Sent photos", value: row.contributors });
  return steps;
}

function trackedLinks(row) {
  if (UNLINKABLE.has(row.referral)) return null;
  const site = `${getConfig().siteUrl}?src=${row.referral}`;
  const bot = `${getConfig().botUrl}?start=${row.referral}`;
  const copyRow = (label, url, hint) =>
    el("div", { className: "copy-row" }, [
      el("div", {}, [
        el("span", { className: "copy-label", textContent: label }),
        el("code", { textContent: url }),
        el("small", { textContent: hint }),
      ]),
      button("Copy", "btn btn-sm", async () => {
        await navigator.clipboard.writeText(url);
        toast("Link copied");
      }),
    ]);
  return el("div", { className: "copy-list" }, [
    copyRow("Landing page", site, "The one to hand out — counts the visit, then the bot."),
    copyRow("Straight to the bot", bot, "Skips the landing page, so visits and clicks can't be counted."),
  ]);
}

function sourceActions(row) {
  if (row.link) {
    return el("div", { className: "actions" }, [
      button("Partner numbers…", "btn btn-sm", () => editPartnerNumbers(row)),
      button("Rename", "btn btn-sm btn-ghost", () => renameLink(row)),
      button("Remove name", "btn btn-sm btn-ghost", () => removeLink(row)),
    ]);
  }
  if (UNLINKABLE.has(row.referral)) return null;
  // Seen in the data under a slug nobody registered — e.g. ?src=poster.
  return el("div", { className: "actions" }, [
    button("Give this source a name", "btn btn-sm", () => addLink(row.referral)),
  ]);
}

const SLUG_PATTERN = "[a-z0-9][a-z0-9\\-]{0,31}";

async function addLink(slug = "") {
  const answer = await ask({
    title: slug ? "Name this source" : "New tracked link",
    text:
      "Hand the link to whoever is sending people our way. Everyone who arrives " +
      "through it — and every photo they later send — is counted under this name.",
    fields: [
      { name: "label", label: "Name", placeholder: "Dana's game app", required: true, maxLength: 60 },
      {
        name: "slug",
        label: "Link code",
        value: slug,
        placeholder: "dana-app",
        required: true,
        pattern: SLUG_PATTERN,
        maxLength: 32,
        hint: "Lowercase letters, digits and dashes. It goes in the link as ?src=…",
      },
    ],
    ok: slug ? "Save" : "Create link",
  });
  if (!answer) return;
  await post("/links", { label: answer.label.trim(), slug: answer.slug.trim() });
  toast("Tracked link saved");
  render();
}

async function editPartnerNumbers(row) {
  const link = row.link;
  const answer = await ask({
    title: `${link.label}: their numbers`,
    text:
      "Running totals from the partner's own dashboard. They go at the top of " +
      "this source's funnel, above what we measure ourselves.",
    fields: [
      { name: "partnerViews", label: "Saw the ad", type: "number", value: link.partnerViews ?? "" },
      { name: "partnerPlays", label: "Played", type: "number", value: link.partnerPlays ?? "" },
      { name: "partnerClicks", label: "Clicked through to us", type: "number", value: link.partnerClicks ?? "" },
    ],
  });
  if (!answer) return;
  const body = Object.fromEntries(
    Object.entries(answer).map(([key, value]) => [key, value === "" ? null : Number(value)]),
  );
  await patch(`/links/${row.referral}`, body);
  toast("Partner numbers saved");
  render();
}

async function renameLink(row) {
  const answer = await ask({
    title: "Rename source",
    fields: [{ name: "label", label: "Name", value: row.link.label, required: true, maxLength: 60 }],
  });
  if (!answer) return;
  await patch(`/links/${row.referral}`, { label: answer.label.trim() });
  render();
}

async function removeLink(row) {
  const ok = await confirmAction({
    title: `Forget “${row.link.label}”?`,
    text: `Its name and partner numbers go. Visits already counted stay, under ?src=${row.referral}.`,
    ok: "Forget",
  });
  if (!ok) return;
  await api(`/links/${row.referral}`, { method: "DELETE" });
  render();
}

// ---- activity over time ----

function activityPanel(daily) {
  const axis = [fmtDay(daily[0].date), "today"];
  // Three charts on their own scales rather than one chart with two axes:
  // visitors and photos differ by an order of magnitude.
  const series = [
    ["media", "Photos received", "photos"],
    ["visitors", "Landing page visitors", "visitors"],
    ["newPeople", "New people in the bot", "new people"],
  ];
  const charts = series.map(([key, title, unit]) => {
    const total = daily.reduce((n, d) => n + d[key], 0);
    return el("figure", { className: "chart" }, [
      el("figcaption", {}, [el("span", { textContent: title }), el("b", { textContent: formatNumber(total) })]),
      columnChart({
        points: daily.map((d) => ({ label: fmtDayLong(d.date), value: d[key] })),
        unit,
        axis,
      }),
    ]);
  });

  const asTable = el("details", { className: "as-table" }, [
    el("summary", { textContent: "Show as a table" }),
    table(
      ["Day", "Photos", "Visitors", "Pressed button", "New in bot"],
      [...daily]
        .reverse()
        .map((d) => [fmtDayLong(d.date), d.media, d.visitors, d.botClicks, d.newPeople]),
    ),
  ]);

  return panel("Last 30 days", null, [], [el("div", { className: "charts" }, charts), asTable]);
}

// ---- contributors ----

function contributorsPanel(c, channels, s) {
  const callout =
    c.topShare >= 0.5
      ? el("p", {
          className: "callout",
          textContent:
            `One person sent ${Math.round(c.topShare * 100)}% of all photos. ` +
            "The dataset is only as varied as the people behind it — more " +
            "photographers means more angles, light and cats.",
        })
      : null;

  const buckets = barList(
    c.buckets.map((b) => ({
      label: b.label === "1 photo" ? "Sent 1 photo" : `Sent ${b.label}`,
      value: b.count,
      display: people(b.count),
    })),
  );

  const channelLine = el("p", {
    className: "muted",
    textContent: channels.length
      ? channels
          .map((ch) => `${channelName(ch.channel)}: ${people(ch.contributors)}, ${plural(ch.media, "photo")}`)
          .join(" · ")
      : "No photos yet.",
  });

  const top = c.top.length
    ? table(
        ["Contributor", "Photos", "Sessions", "Cats", "Days", "Source", "Last photo"],
        c.top.map((t) => [
          `#${t.id} · ${channelName(t.channel)}`,
          t.media,
          t.sessions,
          t.cats,
          t.activeDays,
          SOURCE_NAMES[t.referral]?.[0] || t.referral,
          fmtShortDate(t.lastSeen),
        ]),
      )
    : null;

  return panel(
    "Contributors",
    `${people(s.contributors)} have sent photos. IDs are the first characters of a salted hash — enough to tell people apart here, and nowhere else.`,
    [],
    [callout, buckets, channelLine, top],
  );
}

function healthPanel(s, stalled = { count: 0, items: [] }) {
  const perSession = s.sessions ? (s.media / s.sessions).toFixed(1) : "0";
  const rows = [
    ["Sessions with a location", `${formatNumber(s.sessionsWithLocation)} of ${formatNumber(s.sessions)}`, meter(s.sessionsWithLocation, s.sessions)],
    ["Photos per session, on average", perSession, null],
    ["Videos", formatNumber(s.videos), null],
    ["Duplicates caught", formatNumber(s.duplicates), null],
    ["Started the bot, sent nothing yet", formatNumber(Math.max(0, s.people - s.contributors)), null],
    ["Uploads that never arrived", formatNumber(stalled.count), null],
  ];
  return panel(
    "Bot health",
    "How the collection side is behaving.",
    [],
    [
      el(
        "dl",
        { className: "facts" },
        rows.map(([label, value, gauge]) =>
          el("div", {}, [el("dt", { textContent: label }), el("dd", {}, [value, gauge])]),
        ),
      ),
      stalled.count ? stalledList(stalled) : null,
    ],
  );
}

// Records written as `pending` whose file was never confirmed, an hour or
// more ago (spec §10 write order). The bots have already asked the sender
// to try again; this is so an admin sees that it happened at all.
function stalledList(stalled) {
  const shown = stalled.items.map(
    (item) => `${fmtDate(item.createdAt)} · ${channelName(item.channel)} · photo ${item.photoId}`,
  );
  const more = stalled.count - stalled.items.length;
  if (more > 0) shown.push(`and ${formatNumber(more)} more`);
  return el("div", { className: "muted small" }, [
    el("p", { textContent: "Written, but the photo or video never reached storage:" }),
    el("ul", {}, shown.map((line) => el("li", { textContent: line }))),
  ]);
}

// ---- dataset readiness ----

const CATS_SHOWN = 12;

function datasetPanel(cats, s, minSessions) {
  const rows = cats.map((cat) => ({
    label: cat.name,
    value: cat.media,
    display: plural(cat.media, "photo"),
    note: `${plural(cat.sessions, "session")} · ${plural(cat.contributors, "photographer")}`,
    tag: cat.ready ? "✓ ready" : "needs another encounter",
    tagTone: cat.ready ? "good" : "",
  }));
  const max = Math.max(1, ...rows.map((r) => r.value));
  const list = barList(rows.slice(0, CATS_SHOWN), { max });

  const more =
    rows.length > CATS_SHOWN
      ? button(`Show all ${rows.length} cats`, "btn btn-sm btn-ghost", () => {
          list.replaceWith(barList(rows, { max }));
          more.remove();
        })
      : null;

  return panel(
    "Dataset readiness",
    `A cat can be evaluated once it has photos from ${minSessions} or more separate ` +
      "encounters: one goes into training, another into the held-out test. " +
      "Forty frames of one burst are still one encounter.",
    [],
    [
      el("div", { className: "readiness" }, [
        el("b", { textContent: `${formatNumber(s.catsReady)} of ${plural(s.cats, "cat")} ready` }),
        meter(s.catsReady, s.cats),
      ]),
      cats.length ? list : el("p", { className: "muted", textContent: "No cats yet." }),
      more,
    ],
  );
}

// ---- the model, measured ----

// Two measurements of the same ranking, read the same way (recognition.js
// summarize): live guesses recorded before a person labeled the session, and
// a replay over sessions already labeled, each hidden from the model in turn.
function recognitionPanel(predictions, picks = []) {
  const catName = (id) => state.cats.find((c) => c.catId === id)?.name || "(merged or deleted)";

  // The newest model version only — two versions' guesses are not one number.
  const latest = predictions.reduce(
    (a, p) => (!a || p.predictedAt > a.predictedAt ? p : a),
    null,
  )?.modelVersion;
  const current = predictions.filter((p) => p.modelVersion === latest);
  const measured = current
    .filter((p) => p.truthCatId)
    .map((p) => scoreRow({ sessionId: p.sessionId, catId: p.truthCatId, ranked: p.ranked }));
  const waiting = current.length - measured.length;

  const live = el("div", { className: "model-block" }, [
    el("h4", { textContent: "Live: guessed before labeling" }),
    measured.length
      ? modelResults(summarize(measured), catName)
      : el("p", {
          className: "muted",
          textContent: latest
            ? "No guessed session has been labeled yet."
            : "No guesses yet. Open the queue: the model guesses every session there.",
        }),
    el("p", {
      className: "muted small",
      textContent:
        (latest ? `Model ${latest}. ` : "") +
        (waiting ? `${formatNumber(waiting)} ${waiting === 1 ? "guess" : "guesses"} waiting for a label.` : ""),
    }),
  ]);

  const replayOut = el("div");
  const say = (text) => replayOut.replaceChildren(el("p", { className: "muted", textContent: text }));
  const run = button("Replay on labeled sessions", "btn btn-sm", async () => {
    run.disabled = true;
    // Downloading and learning can take minutes the first time; say so.
    const stop = recognition.onChange((st) => say(`Model: ${st.detail}`));
    try {
      say("Loading the model…");
      const rows = await recognition.replay((done, total) => {
        stop();
        say(`Replaying ${done} of ${total} sessions…`);
      });
      replayOut.replaceChildren(modelResults(summarize(rows), catName));
    } catch (err) {
      replayOut.replaceChildren();
      throw err;
    } finally {
      stop();
      run.disabled = false;
    }
  });
  const replay = el("div", { className: "model-block" }, [
    el("h4", { textContent: "Replay: every labeled session, hidden in turn" }),
    el("p", {
      className: "muted small",
      textContent:
        "Each session is matched against the cat's other sessions and every other cat. " +
        "The first run downloads the model (about 40 MB, once) and looks at every labeled photo once.",
    }),
    run,
    replayOut,
  ]);
  const loop = el("div", { className: "model-block" }, [
    el("h4", { textContent: "Contributors: the app's guess, their answer" }),
    picksResults(picks, catName),
  ]);

  return panel(
    "Recognition model",
    "The model ranks the known cats for every session in the queue and records that " +
      "ranking before anyone labels it. Nobody sees it until they have chosen. It only " +
      "ranks: there is no auto-accept and no “new cat” verdict until these numbers earn one.",
    [],
    [live, loop, replay],
  );
}

// The product loop: the phone showed its top three, a contributor answered,
// and an admin later labeled the encounter without seeing either. Scored
// against that label — the "pick from 3" the public app will run.
function picksResults(picks, catName) {
  const scored = picks.filter((p) => p.truthCatId);
  if (!scored.length) {
    return el("p", {
      className: "muted",
      textContent: picks.length
        ? `${plural(picks.length, "answer")} waiting for a label.`
        : "No answers yet. Contributors who turn on cat guesses in Capture answer here.",
    });
  }
  const knownBefore = (p) => p.ranked.some((r) => r.catId === p.truthCatId);
  const cat = scored.filter((p) => p.choice === "cat");
  const right = cat.filter((p) => p.catId === p.truthCatId).length;
  const none = scored.filter((p) => p.choice === "none");
  const noneRight = none.filter((p) => !p.shown.includes(p.truthCatId)).length;
  const unsure = scored.filter((p) => p.choice === "unsure").length;
  const offered = scored.filter((p) => p.shown.includes(p.truthCatId)).length;
  const pct = (n, d) => (d ? `${Math.round((n / d) * 100)}%` : "—");

  const perCat = new Map();
  for (const p of cat) {
    const row = perCat.get(p.truthCatId) || { answers: 0, right: 0 };
    row.answers += 1;
    if (p.catId === p.truthCatId) row.right += 1;
    perCat.set(p.truthCatId, row);
  }
  return el("div", {}, [
    el("div", { className: "stats-grid model-grid" }, [
      statTile({ label: "Picked a cat, and right", value: pct(right, cat.length), note: `${right} of ${cat.length}` }),
      statTile({
        label: "Right cat was offered",
        value: pct(offered, scored.length),
        note: `in the three shown, ${offered} of ${scored.length} encounters`,
      }),
      statTile({
        label: "“None of these”",
        value: formatNumber(none.length),
        note: `${noneRight} rightly: the cat was not among the three`,
      }),
      statTile({ label: "“Not sure”", value: formatNumber(unsure), note: `of ${scored.length} answered encounters` }),
    ]),
    el("p", {
      className: "muted small",
      textContent:
        `${scored.filter(knownBefore).length} of ${scored.length} were cats the app already knew. ` +
        (picks.length > scored.length ? `${picks.length - scored.length} more waiting for a label.` : ""),
    }),
    perCat.size
      ? table(
          ["Cat", "Answers", "Right"],
          [...perCat].map(([id, r]) => [catName(id), r.answers, r.right]),
        )
      : null,
  ]);
}

function modelResults(sum, catName) {
  const pct = (n) => (sum.known ? `${Math.round((n / sum.known) * 100)}%` : "—");
  const chance = (k) =>
    sum.candidates ? `chance ≈ ${Math.round(Math.min(1, k / sum.candidates) * 100)}%` : "";
  const score = (x) => (x == null ? "—" : x.toFixed(2));
  return el("div", {}, [
    el("div", { className: "stats-grid model-grid" }, [
      statTile({ label: "Right cat first", value: pct(sum.top1), note: `${sum.top1} of ${sum.known} · ${chance(1)}` }),
      statTile({ label: "In the top 3", value: pct(sum.top3), note: `${sum.top3} of ${sum.known} · ${chance(3)}` }),
      statTile({ label: "In the top 5", value: pct(sum.top5), note: `${sum.top5} of ${sum.known} · ${chance(5)}` }),
      statTile({
        label: "Cats it had never seen",
        value: formatNumber(sum.fresh),
        note: "sessions of a cat with no other photos; only a threshold could catch these",
      }),
    ]),
    el("p", {
      className: "muted small",
      textContent:
        `Median top score: right ${score(sum.medianTop.right)} · wrong ${score(sum.medianTop.wrong)} · ` +
        `never-seen ${score(sum.medianTop.fresh)}. While these overlap, no threshold can say ` +
        "“this is her” or “new cat”.",
    }),
    sum.perCat.length
      ? table(
          ["Cat", "Sessions", "Right first", "In top 3"],
          sum.perCat.map((c) => [catName(c.catId), c.sessions, c.top1, c.top3]),
        )
      : null,
  ]);
}

// A table that turns into labelled stacks on a phone (styles.css): each cell
// carries its column name for the narrow layout to show.
function table(columns, rows) {
  return el("div", { className: "table-wrap" }, [
    el("table", { className: "table" }, [
      el("thead", {}, [el("tr", {}, columns.map((c) => el("th", { textContent: c })))]),
      el(
        "tbody",
        {},
        rows.map((cells) =>
          el(
            "tr",
            {},
            cells.map((cell, i) =>
              el("td", {
                textContent: typeof cell === "number" ? formatNumber(cell) : cell ?? "—",
                attrs: { "data-label": columns[i] },
              }),
            ),
          ),
        ),
      ),
    ]),
  ]);
}

// --------------------------------------------------------------------------
// Admins
// --------------------------------------------------------------------------

const ROLE_HELP = {
  admin: "Everything: labeling, new cats, merging, deleting, stats and people.",
  user: "Photographs cats in the app and browses the cats. No labeling, no deleting.",
};

// Everyone who has opened the member app (B8c), under the allowlist: a ban
// stops a person writing anything and hides their posts until it is
// lifted. An admin is not banned (the API refuses), so admins have no
// button. With the account's `cases` flag on (09-cases.md), every member
// uses cases and there is no mark to set (H6 retired the two switches); a
// person whose cases two false reports stopped has "Lift" beside them.
function appPeoplePanel(people, admins, casesOn = false) {
  if (!people.length) return null;
  const roles = Object.fromEntries(admins.map((a) => [a.email, a.role]));
  return el("section", { className: "app-people" }, [
    sectionHead("People in the app", `${plural(people.length, "account")} · newest first`),
    el(
      "div",
      { className: "card" },
      people.map((p) => {
        const banned = p.status === "banned";
        const isAdminToo = roles[p.email] === "admin";
        const ban = button("Ban", "btn btn-sm btn-danger", async () => {
          const ok = await confirmAction({
            title: `Ban @${p.username}?`,
            text: "They can write nothing more in the app or in Capture, and nobody sees their posts or their page, until you unban them.",
            ok: "Ban",
          });
          if (!ok) return;
          await post(`/people/${p.userId}/ban`);
          toast(`@${p.username} is banned`);
          render();
        });
        const unban = button("Unban", "btn btn-sm", async () => {
          await post(`/people/${p.userId}/unban`);
          toast(`@${p.username} is unbanned`);
          render();
        });
        return el("div", { className: "row person", attrs: { "data-user": p.userId } }, [
          el("span", { className: "row-main" }, [
            el("strong", { textContent: `@${p.username}` }),
            el("span", { className: "muted small", textContent: ` ${p.email}` }),
          ]),
          banned ? el("span", { className: "tag", textContent: "banned" }) : null,
          p.status === "deleting" ? el("span", { className: "tag", textContent: "being deleted" }) : null,
          banned ? unban : isAdminToo || p.email === state.email || p.status !== "active" ? null : ban,
          casesOn && p.casesStopped ? casesStop(p) : null,
        ]);
      }),
    ),
  ]);
}

// Two of a person's cases closed as false reports stop their cases (CA8):
// they open none until an admin looks and lifts it here. The count stays,
// so the next false report stops them again.
function casesStop(p) {
  const lift = button("Lift", "btn btn-sm", async () => {
    const ok = await confirmAction({
      title: `Lift the stop on @${p.username}'s cases?`,
      text: "Two of their cases were closed as false reports. Once lifted they can open cases again; the next false report stops them again.",
      ok: "Lift",
      danger: false,
    });
    if (!ok) return;
    await put(`/people/${p.userId}/cases`, { stopped: false });
    toast(`@${p.username} can open cases again`);
    render();
  });
  lift.setAttribute("aria-label", `Lift the stop on @${p.username}'s cases`);
  return el("span", { className: "cases-stop" }, [
    el("span", { className: "tag", textContent: "cases stopped: false reports" }),
    lift,
  ]);
}

// The number a reporter is shown to call when it is an emergency
// (09-cases.md, CA4), and who answers it. Shown only with the account's
// `cases` flag on. It may be a person's phone: it is kept in the table, set
// here, and the API never logs it. An empty number clears it, and with none
// set no case can be opened.
function casesNumberPanel(settings) {
  const number = el("input", {
    type: "tel",
    value: settings.number || "",
    placeholder: "Number to call",
    maxLength: 40,
    autocomplete: "off",
    attrs: { "aria-label": "Number to call" },
  });
  const label = el("input", {
    type: "text",
    value: settings.label || "",
    placeholder: "Who answers",
    maxLength: 60,
    autocomplete: "off",
    attrs: { "aria-label": "Who answers the number" },
  });
  const form = el("form", { className: "inline-form cases-number-form" }, [
    number,
    label,
    el("button", { className: "btn btn-primary", textContent: "Save" }),
  ]);
  form.onsubmit = guard(async (event) => {
    event.preventDefault();
    const wanted = number.value.trim();
    await put("/cases/settings", { number: wanted, label: label.value.trim() });
    toast(wanted ? "The number to call is set" : "The number to call is cleared");
    render();
  });
  return el("section", { className: "cases-number" }, [
    sectionHead("Cases: the number to call", "Shown to whoever opens a case, for when it is an emergency."),
    el("div", { className: "card" }, [
      settings.number
        ? el("p", { className: "cases-number-now" }, [
            el("strong", { textContent: settings.number }),
            settings.label ? el("span", { textContent: ` · ${settings.label}` }) : null,
          ])
        : el("p", {
            className: "cases-number-none",
            textContent: "No number is set: cases cannot be opened until one is.",
          }),
      form,
      el("p", { className: "cases-number-help", textContent: "Leave the number empty and save to clear it." }),
    ]),
  ]);
}

async function renderAdmins(isCurrent = () => true) {
  const [{ admins }, { people: appPeople, casesOn }] = await Promise.all([
    cachedGet("/admins"),
    cachedGet("/people").catch(() => ({ people: [] })),
  ]);
  const casesSettings = casesOn ? await cachedGet("/cases/settings").catch(() => null) : null;
  if (!isCurrent()) return;

  const input = el("input", {
    type: "email",
    required: true,
    placeholder: "someone@gmail.com",
    autocomplete: "off",
    attrs: { "aria-label": "Google account email" },
  });
  const role = roleSelect("user", "Role for the new person");
  const form = el("form", { className: "inline-form" }, [
    input,
    role,
    el("button", { className: "btn btn-primary", textContent: "Add" }),
  ]);
  form.onsubmit = guard(async (event) => {
    event.preventDefault();
    const email = input.value.trim();
    await post("/admins", { email, role: role.value });
    toast(`${email} can now sign in as ${role.value === "admin" ? "an admin" : "a user"}`);
    render();
  });

  const byRole = (a, b) => (a.role === b.role ? a.email.localeCompare(b.email) : a.role === "admin" ? -1 : 1);

  $("#main").replaceChildren(
    sectionHead("People", "Only these Google accounts can sign in."),
    el("div", { className: "card" }, [
      form,
      el("dl", { className: "role-help" }, [
        ...["admin", "user"].flatMap((r) => [
          el("dt", { textContent: r === "admin" ? "Admin" : "User" }),
          el("dd", { textContent: ROLE_HELP[r] }),
        ]),
      ]),
      ...[...admins].sort(byRole).map((admin) => {
        const you = admin.email === state.email;
        const remove = button("Remove", "btn btn-sm btn-danger", async () => {
          const ok = await confirmAction({
            title: "Remove this person?",
            text: `${admin.email} will no longer be able to sign in. Photos they sent stay.`,
            ok: "Remove",
          });
          if (!ok) return;
          await api(`/admins/${encodeURIComponent(admin.email)}`, { method: "DELETE" });
          toast("Removed");
          render();
        });
        remove.disabled = you;

        const select = roleSelect(admin.role, `Role of ${admin.email}`);
        select.disabled = you;
        select.title = you ? "Nobody can change their own role" : "";
        select.onchange = guard(async () => {
          if (select.value === "admin") {
            const ok = await confirmAction({
              title: "Make this person an admin?",
              text: `${admin.email} will be able to label, merge and delete photos, and manage people.`,
              ok: "Make admin",
              danger: false,
            });
            if (!ok) {
              select.value = admin.role;
              return;
            }
          }
          await patch(`/admins/${encodeURIComponent(admin.email)}`, { role: select.value });
          toast(`${admin.email} is now ${select.value === "admin" ? "an admin" : "a user"}`);
          render();
        });

        return el("div", { className: "row person" }, [
          el("span", { className: "row-main", textContent: admin.email }),
          you
            ? el("span", { className: "tag", textContent: "you" })
            : admin.addedAt === "bootstrap"
              ? el("span", { className: "tag", textContent: "bootstrap" })
              : null,
          select,
          remove,
        ]);
      }),
    ]),
    ...[casesSettings ? casesNumberPanel(casesSettings) : null, appPeoplePanel(appPeople, admins, casesOn)].filter(
      Boolean,
    ),
  );
}

function roleSelect(value, label) {
  const select = el("select", { className: "btn btn-select btn-sm", attrs: { "aria-label": label } }, [
    el("option", { value: "user", textContent: "User" }),
    el("option", { value: "admin", textContent: "Admin" }),
  ]);
  select.value = value;
  return select;
}

// --------------------------------------------------------------------------
// Lightbox — steps through the session (or cat) a photo was opened from
// --------------------------------------------------------------------------

const lightbox = { list: [], index: 0 };

function openLightbox(photo, list = [photo]) {
  lightbox.list = list;
  lightbox.index = Math.max(0, list.indexOf(photo));
  showLightboxPhoto();
  $("#lightbox").hidden = false;
  document.body.classList.add("no-scroll");
}

function showLightboxPhoto() {
  const photo = lightbox.list[lightbox.index];
  const isVideo = photo.mediaType === "video";

  $("#lightbox-img").hidden = isVideo;
  $("#lightbox-video").hidden = !isVideo;
  if (isVideo) {
    $("#lightbox-img").removeAttribute("src");
    $("#lightbox-video").src = photo.videoUrl;
  } else {
    $("#lightbox-video").pause();
    $("#lightbox-video").removeAttribute("src");
    $("#lightbox-img").src = photo.mediumUrl;
  }

  $("#lightbox-reject").hidden = !isAdmin();
  const many = lightbox.list.length > 1;
  for (const nav of document.querySelectorAll(".lightbox-nav")) nav.hidden = !many;
  $("#lightbox-count").textContent = many ? `${lightbox.index + 1} / ${lightbox.list.length}` : "";

  const catName = state.cats.find((c) => c.catId === photo.catId)?.name;
  $("#lightbox-caption").textContent = [
    photo.capturedAt ? fmtDate(photo.capturedAt) : null,
    photo.width && photo.height ? `${photo.width}×${photo.height}` : null,
    photo.durationSeconds ? `${photo.durationSeconds}s` : null,
    catName || (photo.catId ? "labeled" : photo.status),
  ]
    .filter(Boolean)
    .join(" · ");
}

function stepLightbox(delta) {
  const n = lightbox.list.length;
  if (n < 2) return;
  lightbox.index = (lightbox.index + delta + n) % n;
  showLightboxPhoto();
}

function closeLightbox() {
  if ($("#lightbox").hidden) return;
  $("#lightbox").hidden = true;
  $("#lightbox-img").removeAttribute("src");
  $("#lightbox-video").pause();
  $("#lightbox-video").removeAttribute("src");
  document.body.classList.remove("no-scroll");
}

function wireLightbox() {
  $(".lightbox-close").onclick = closeLightbox;
  $(".lightbox-nav.prev").onclick = () => stepLightbox(-1);
  $(".lightbox-nav.next").onclick = () => stepLightbox(1);
  $("#lightbox").onclick = (event) => {
    if (event.target.id === "lightbox" || event.target.classList.contains("lightbox-stage")) closeLightbox();
  };

  // Swipe left/right on a phone. A mostly-vertical drag is left alone.
  let start = null;
  const stage = $(".lightbox-stage");
  stage.addEventListener("pointerdown", (e) => (start = { x: e.clientX, y: e.clientY }));
  stage.addEventListener("pointerup", (e) => {
    if (!start) return;
    const dx = e.clientX - start.x;
    const dy = e.clientY - start.y;
    start = null;
    if (Math.abs(dx) > 50 && Math.abs(dx) > Math.abs(dy) * 1.5) stepLightbox(dx < 0 ? 1 : -1);
  });

  $("#lightbox-reject").onclick = guard(async () => {
    const photo = lightbox.list[lightbox.index];
    if (!photo || !(await confirmDeletePhoto())) return;
    await post(`/photos/${photo.photoId}/reject`);
    toast("Photo deleted");
    lightbox.list = lightbox.list.filter((p) => p !== photo);
    if (!lightbox.list.length) closeLightbox();
    else {
      lightbox.index = Math.min(lightbox.index, lightbox.list.length - 1);
      showLightboxPhoto();
    }
    render();
  });

  document.addEventListener("keydown", (event) => {
    if ($("#lightbox").hidden) return;
    if (event.key === "Escape") closeLightbox();
    if (event.key === "ArrowLeft") stepLightbox(-1);
    if (event.key === "ArrowRight") stepLightbox(1);
  });
}

// --------------------------------------------------------------------------
// Formatting
// --------------------------------------------------------------------------

const plural = (n, word) => `${formatNumber(n)} ${word}${n === 1 ? "" : "s"}`;
const people = (n) => (n === 1 ? "1 person" : `${formatNumber(n)} people`);
const byName = (a, b) => a.name.localeCompare(b.name);

function channelName(channel) {
  return { whatsapp: "WhatsApp", telegram: "Telegram", app: "the app" }[channel] || "Telegram";
}

function fmtDate(iso) {
  if (!iso) return "";
  return new Date(iso).toLocaleString(undefined, {
    dateStyle: "medium",
    timeStyle: "short",
  });
}

function fmtShortDate(iso) {
  if (!iso) return "—";
  return new Date(iso).toLocaleDateString(undefined, { day: "numeric", month: "short" });
}

function fmtTime(iso) {
  return new Date(iso).toLocaleTimeString(undefined, { hour: "2-digit", minute: "2-digit" });
}

// Calendar days from the API are plain YYYY-MM-DD; read them as local noon
// so no timezone can tip them onto the neighbouring day.
const dayDate = (day) => new Date(`${day}T12:00:00`);
const fmtDay = (day) => dayDate(day).toLocaleDateString(undefined, { day: "numeric", month: "short" });
const fmtDayLong = (day) =>
  dayDate(day).toLocaleDateString(undefined, { weekday: "short", day: "numeric", month: "short" });

// --------------------------------------------------------------------------
// Boot
// --------------------------------------------------------------------------

const DESK_KEY = "bgucats.desk";

function rememberDesk() {
  try {
    if (new URLSearchParams(location.search).has("desk")) sessionStorage.setItem(DESK_KEY, "1");
    return sessionStorage.getItem(DESK_KEY) === "1";
  } catch {
    return true; // no storage: stay where the person is
  }
}

async function boot() {
  if (!isInstalled()) {
    showInstallPage();
    return;
  }
  useConfig(await (await fetch("/config.json")).json());
  // Read by the simulator check (.github/workflows/ios.yml): a build whose
  // sign-in plugin did not register must not reach TestFlight.
  if (isNative()) console.info(`native sign-in: ${nativeSignIn() ? "ready" : "missing"}`);

  $("#login-button").onclick = guard(() => login({ onRefused: showLogin }));
  $("#logout").onclick = () => logout();
  wireLightbox();
  closeOnBackdrop($("#picker"));
  closeOnBackdrop($("#ask"));
  for (const tab of document.querySelectorAll(".tab")) {
    tab.onclick = () => setView(tab.dataset.view);
  }

  // Which page is the front door: the desk, or the member app (frontDoor in
  // config.json, docs/app-plan/05-client.md). `?desk` keeps the desk for
  // the rest of the session, which is how an admin reaches it once the
  // front door is the app.
  const wantsDesk = rememberDesk();
  await consumeCallback();
  const back = takeReturnTo();
  if (back) {
    location.replace(back); // a sign-in the member app started
    return;
  }
  if (getConfig().frontDoor === "app" && !wantsDesk) {
    location.replace("/app.html");
    return;
  }

  const token = await idToken();
  if (!token) {
    showLogin();
    return;
  }

  state.email = (claims(token).email || "").toLowerCase();
  saveTokens(readTokens()); // the worker's copy, for sign-ins older than it
  // The role is not in the token — it lives on the allowlist item, so a
  // change takes effect on the next load rather than at token expiry.
  try {
    const me = await api("/me");
    state.role = me.role;
    state.social = !!me.social;
    $("#new-app").hidden = !me.social;
    localStorage.setItem(ROLE_KEY, state.role);
  } catch (err) {
    if (err.status === 403) {
      // Signed in fine, but not on the list (or taken off it). Forget the
      // tokens, or every launch would try them again and land here again.
      forgetSignIn(
        `${state.email || "This Google account"} cannot sign in to BGU Cats yet. ` +
          "Sign in with a different Google account.",
      );
      showLogin();
      return;
    }
    state.role = localStorage.getItem(ROLE_KEY);
    if (err.status || !state.role) throw err; // refused, or never signed in here
  }
  document.body.dataset.role = state.role;
  $("#brand-role").textContent = isAdmin() ? "labeling desk" : "capture";
  for (const tab of document.querySelectorAll(".tab")) {
    tab.hidden = ADMIN_VIEWS.has(tab.dataset.view) && !isAdmin();
  }
  // The model is published to the site's /model/. Inside the iPhone app the
  // site is another origin (the packed config's apiBase), reached with
  // CORS (infra/main/web.tf) and kept on the phone (recognition.js, N1).
  recognition = createRecognition({ api, post, base: isNative() ? getConfig().apiBase || "" : "" });
  capture = createCapture({
    el,
    button,
    toast,
    api,
    cachedGet,
    post,
    sectionHead,
    plural,
    fmtDate,
    emptyState,
    recognition,
    isAdmin,
  });

  $("#who-email").textContent = state.email;
  $("#login").hidden = true;
  $("#app").hidden = false;
  setView(capture.hasOpenEncounter() ? "capture" : homeView());
}

// Installable, and the app shell opens without a connection. sw.js never
// touches /api/ or photos, and fetches code from the network first, so a
// deploy still reaches everyone on their next load (web.tf).
// The iPhone app needs none of it: its files are already on the phone.
if ("serviceWorker" in navigator && !isNative()) {
  navigator.serviceWorker.register("/sw.js").catch(() => {});
}

boot().catch((err) => {
  if (!isInstalled()) return;
  showLogin();
  toast(err.message, true);
});
