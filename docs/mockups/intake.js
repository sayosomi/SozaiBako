// 操作見本用の架空の背景画
const tones = [
  "3586d2 9edff0 fff3db 76b6ca 397ca1 174369 69d7cd 2983b2 fff7ce",
  "995593 ffaf94 ffd5aa cc82a2 935688 493968 ffbb8d 9c609f fff3c7",
  "2486af f4e7af fffae0 95c4af 468988 19475d 7fd6c5 306882 fff8c6",
  "292558 71689f c39fc1 5a5389 353564 212141 958acd 363768 fff1bb",
  "e16c55 ffd287 fff2bd e9a278 a55865 573751 ffba72 9c4d71 fff8c7",
  "5676b7 f3b6c6 fff0cf bca4be 837ba3 424270 a2cddb 5578a3 fff5cd",
  "20457e 6ac5cf f2f4df 4891aa 305e8d 192f5e 5bbaca 184179 fffada",
].map((l) => l.split(" ").map((c) => "#" + c));
function landscape(n) {
  const t = ([0, 1, 2, 3, 4, 6, 5, 2, 0, 3, 1, 0, 2, 5, 6, 4][n % 16] + Math.floor(n / 16) * 3) % 7;
  const [sky, haze, fog, far, mid, dark, foam, sea, shine] = tones[t];
  const scene = (n + Math.floor(n / 8) * 3) % 8;
  let seed = 353 + 4172 * n;
  const rnd = () => (seed = (seed * 16807) % 2147483647) / 2147483647;
  const times = (m, f) => Array.from({ length: m }, (_, i) => f(i)).join("");
  const tag = "s" + n,
    cx = 53 + Math.floor(rnd() * 205),
    cy = t === 3 ? 40 : 50 + Math.floor(rnd() * 22);
  function grad(name, a, b) {
    return `<linearGradient id="${tag + name}" x2="0" y2="1"><stop stop-color="${a}"/><stop offset="1" stop-color="${b}"/></linearGradient>`;
  }
  const clouds = (x, y, z) => `<g transform="translate(${x} ${y}) scale(${z})" fill="${fog}">
  <path opacity=".72" d="M-75 1q9-6 20-6q4-11 16-10q8-14 20-9q3-19 22-16q10-19 27-12q16 6 16 24q14-3 20 13q14 0 17 10L102 0Z"/>
  <path d="M-51-7q6-9 12-8q8-14 20-9q3-19 22-16q10-19 27-12q16 6 16 24q14-3 20 13q-13-10-23-6q-5-26-24-17q-15-2-21 10q-16-4-23 10q-16-4-26 11Z"/>
  <path opacity=".48" d="M-87 4h176l-60 4h-68Z M-38-31h35l-12 3Z"/></g>`;
  const land = (y, color, phase, rise) =>
    `<path d="M-6 111${times(25, (i) => `L${i * 14 - 5} ${(y - rise * Math.cos(i * 0.46 + phase) - rnd() * 10).toFixed(0)}`)}V115H-6Z" fill="${color}"/>`;
  const bridge = `<g><path fill="${dark}" d="M0 129H320V134H0Z${times(8, (i) => "M" + (i * 47 + 5) + " 134h10v23h-10Z")}"/>
 <g transform="translate(${20 + (n % 3) * 29} 110)"><rect x="0" y="0" width="136" height="19" rx="4" fill="${dark}"/>
 ${times(3, (i) => `<rect x="${i * 46}" width="44" height="17" rx="2.5" fill="#ffecd4"/>`)}
 <path d="M1 12H135V16H1Z" fill="#d85950"/>
 ${times(12, (i) => `<rect x="${4 + i * 11 + (i > 3 ? 2 : 0) + (i > 7 ? 2 : 0)}" y="3" width="7" height="6" rx="1" fill="${mid}"/>`)}</g>
 <path stroke="${dark}" fill="none" stroke-width="2" d="M64 130V81h-8m8 5h8M244 130V81h-8m8 5h8"/>
 <path stroke="${dark}" fill="none" stroke-width=".85" d="M0 87L64 83Q160 97 244 83L320 90"/></g>`;
  const mill = (x, y, h) =>
    `<g transform="translate(${x} ${y}) scale(${h})" fill="${t === 3 ? dark : fog}"><path d="M-3 0L-1 -54H1L3 0Z"/><circle cy="-54" r="3"/><g transform="translate(0 -54) rotate(${n * 28})">${times(3, (i) => `<path transform="rotate(${120 * i})" d="M0 0L-3-10L1-41L1-5Z"/>`)}</g></g>`;
  const pine = (x, y, h) =>
    `<path transform="translate(${x} ${y}) scale(${h})" d="M0 0L-7 12H-4L-12 25H-7L-15 37H-2V45H2V37H15L7 25H12L4 12H7Z" fill="${dark}"/>`;
  const cottage = (x, y, s) =>
    `<g transform="translate(${x} ${y}) scale(${s})"><path fill="${t === 3 ? mid : fog}" d="M0 0h28v15H0Z"/><path fill="${t === 3 ? dark : "#bf5a55"}" d="M-3 1L3-8H25L31 1Z"/><path fill="${t === 3 ? shine : dark}" d="M4 4h4v5H4ZM20 4h4v5H20ZM12 5h4v10h-4Z"/></g>`;
  const port = times(8, (i) => cottage(8 + i * 23, 103 - Math.round(rnd() * 13), 0.6 + rnd() * 0.42));
  const pier = `<path d="M240 180 177 121H155L96 180ZM90 146V174H94V146ZM132 128V144H136V128ZM203 128V144H207V128ZM248 146V174H252V146Z" fill="${dark}"/>
 <path stroke="${mid}" stroke-width="2" d="M112 169H227M125 156H211M136 146H199M145 137H190M151 130H183"/>`;
  const hill =
    scene === 5
      ? `<path fill="${mid}" d="M0 144Q48 117 104 109T244 127L320 102V160H0Z"/>${mill(80, 127, 0.71)}${mill(159, 123, 0.98)}${mill(219, 123, 0.53)}`
      : "";
  const stars = times(
    36,
    () =>
      `<circle cx="${Math.round(320 * rnd())}" cy="${Math.round(90 * rnd())}" r="${(0.45 + rnd() * 0.7).toFixed(1)}" fill="${fog}"/>`,
  );
  const lower =
    scene === 0
      ? `${cottage(233, 119, 1.3)}<path d="M140 180L164 161L234 135L284 129L320 112V180Z" fill="${mid}"/>${pine(279, 88, 1.12)}${pine(304, 76, 1.3)}`
      : scene === 2
        ? bridge
        : scene === 3
          ? pier
          : scene === 4
            ? port + `<path d="M0 105L200 114L100 121H0Z" fill="${dark}"/>`
            : hill;
  const coastal = [1, 6, 7].includes(scene);
  if (coastal) {
    const num =
      scene === 1
        ? [1, 4, 10, 13, 19, 28, 43][t]
        : scene === 6
          ? [6, 15, 9, 3, 18, 12, 27][t]
          : [2, 8, 23, 17, 11, 5, 20][t];
    return art(num, Math.floor(n / 8), tag + "o");
  }
  return `<svg viewBox="0 0 320 180" aria-hidden="true"><defs>${grad("sky", sky, haze)}${grad("water", foam, sea)}</defs>
 <rect width="320" height="180" fill="url(#${tag}sky)"/>
 ${t === 3 || t === 6 ? stars : ""}
 <circle cx="${cx}" cy="${cy}" r="33" fill="${shine}" opacity=".2"/><circle cx="${cx}" cy="${cy}" r="22" fill="${shine}"/>
 <g opacity="${t === 3 || t === 6 ? 0.25 : 0.94}">${clouds(cx > 160 ? 28 : 278, 85, 0.8 + rnd() * 0.63)}${clouds(cx > 160 ? 284 : 41, 85, 0.49 + rnd() * 0.4)}</g>
 ${land(90, far, n, 14)}${land(106, mid, n + 1, 10)}
 <rect width="320" y="108" height="72" fill="url(#${tag}water)"/>
 ${times(83, (i) => `<rect x="${Math.round(i < 30 ? cx + (rnd() - 0.5) * 56 : 320 * rnd())}" y="${Math.round(108 + rnd() * 67)}" width="${Math.round(2 + rnd() * 19)}" height="1.5" opacity="${i < 30 ? 0.65 : 0.28}" fill="${shine}"/>`)}
 ${lower}
 <path d="M0 147L26 150L34 144L83 161L104 180H0ZM320 148L269 160L255 169L231 180H320Z" fill="${dark}"/>
 ${scene === 0 ? pine(12, 84, 1.7) + pine(35, 106, 1.26) : ""}
 ${times(4, (i) => `<path transform="translate(${(cx < 160 ? 191 : 40) + i * 13} ${Math.round(20 + rnd() * 25)}) scale(.68)" fill="${dark}" d="M-10 0Q-2 0 0 5Q4 -2 11 -3Q5 0 0 7Z"/>`)}
 </svg>`;
}

const $ = (s) => document.querySelector(s),
  all = (s) => Array.from(document.querySelectorAll(s));
const icon = (id) => `<svg aria-hidden="true"><use href="#i-${id}"></use></svg>`;
const esc = (v) =>
  String(v)
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#39;");
const cap = (v) => `<kbd>${esc(v)}</kbd>`;
const unique = (a) => [...new Set(a)];
const norm = (v) => v.trim().normalize("NFKC").toLowerCase();
const shorten = (v, n = 16) => (Array.from(v).length > n ? Array.from(v).slice(0, n).join("") + "…" : v);
all("[data-i]").forEach((el) => (el.outerHTML = icon(el.dataset.i)));
const app = $(".app"),
  dialog = $("dialog");
function dateOf(offset = 0) {
  const d = new Date();
  d.setDate(d.getDate() + offset);
  return [
    d.getFullYear(),
    String(d.getMonth() + 1).padStart(2, "0"),
    String(d.getDate()).padStart(2, "0"),
  ].join("-");
}
const start = location.hash,
  initialImages = 50;
const recent = [
  { name: "海辺の風景セット", author: "灯台舎", url: "https://example.com/todai/seaside" },
  { name: "夏の背景集", author: "風待ち工房", url: "https://example.com/kaze/summer" },
  { name: "風景素材 Vol.3", author: "さざなみ文庫", url: "https://example.com/wave/vol3" },
];
const sources = structuredClone(recent);
const pics = Array.from({ length: 62 }, (_, id) => {
  const previous = id >= initialImages,
    index = String(previous ? id - 49 : id + 1).padStart(2, "0");
  const shop = sources[1 + (id % 2)];
  return {
    id,
    name: previous ? "旅の記録_" + index + ".png" : "seaside_" + index + ".png",
    incoming: !previous,
    registered: previous,
    tags: previous
      ? [
          ["海", "夕暮れ", "背景"],
          ["風景", "夏", "旅行"],
          ["背景", "青空", "海"],
        ][id % 3]
      : [],
    url: previous ? shop.url : "",
    author: previous ? shop.author : "",
    date: previous ? dateOf(-7) : "",
    group: previous ? shop.name : "",
    terms: "",
    memo: "",
    fav: previous && id % 4 === 0,
  };
});
const pending = () => pics.filter((p) => !p.registered && p.incoming);
const incoming = () => pics.filter((p) => p.incoming);
const symbols = document.createElementNS("http://www.w3.org/2000/svg", "svg");
symbols.setAttribute("aria-hidden", "true");
symbols.style.cssText = "position:absolute;width:0;height:0;overflow:hidden";
symbols.innerHTML =
  "<defs>" +
  pics
    .map(
      (p) =>
        '<symbol id="art' +
        p.id +
        '" viewBox="0 0 320 180">' +
        landscape(p.id).split('aria-hidden="true">').slice(1).join("").slice(0, -6) +
        "</symbol>",
    )
    .join("") +
  "</defs>";
document.body.prepend(symbols);
const artThumb = (id) =>
  '<svg viewBox="0 0 320 180" class="art" aria-hidden="true"><use href="#art' + id + '"/></svg>';
let filter = "all",
  mini = innerWidth < 630 || start.includes("mini"),
  light = start.includes("light"),
  editing = false,
  front = false;
let notice = "new",
  selection = new Set(),
  lastAnchor = -1,
  focusId = 0,
  visible = [],
  queue = [],
  groupTags = [],
  history = [],
  latest = null,
  paused = false,
  toastTimer,
  composing = false;
const isNarrow = () => app.clientWidth <= 805;
const item = () => pics[focusId];
function showMsg(msg) {
  $("#toast").hidden = false;
  $("#toast").textContent = msg;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => ($("#toast").hidden = true), 2400);
}
function draft() {
  return {
    url: $("#url").value.trim(),
    author: $("#author").value.trim(),
    date: $("#date").value,
    group: $("#group").checked ? $("#setName").value.trim() : "",
    terms: $("#group").checked
      ? $("#same").checked
        ? $("#url").value.trim()
        : $("#license").value.trim()
      : "",
    memo: $("#group").checked ? $("#memo").value.trim() : "",
    tags: [...groupTags],
  };
}
function clearForm() {
  $("#form").reset();
  $("#date").value = dateOf();
  $("#setName").value = pics.some((a) => a.group === sources[0].name) ? "" : sources[0].name;
  $("#recent").hidden = true;
  $("#history").setAttribute("aria-expanded", "false");
  groupTags = [];
  $("#fields").scrollTop = 0;
}
function match(a, id) {
  if (id === "all") return true;
  if (id === "new") return a.incoming;
  if (id === "pending") return a.incoming && !a.registered;
  if (id === "fav") return a.fav;
  if (id === "missing") return !a.url;
  if (id.startsWith("tag:")) return a.tags.includes(id.slice(4));
  return a.group === id.slice(6);
}
const mainRows = [
  ["all", "stack", "すべての素材"],
  ["new", "tray", "今回の取り込み"],
  ["pending", "time", "登録待ち"],
  ["fav", "star", "お気に入り"],
  ["missing", "url", "配布元未登録"],
];
function nameOf(id) {
  return mainRows.find((row) => row[0] === id)?.[2] ?? id.slice(id.indexOf(":") + 1);
}
function focusList() {
  $("#results").focus({ preventScroll: true });
}
function showCursor() {
  $('[data-id="' + focusId + '"]')?.scrollIntoView({ block: "nearest" });
}
function screen(mode = front) {
  front = mode;
  app.classList.toggle("front", front);
  app.classList.remove("navopen");
}
function paint() {
  document.documentElement.dataset.theme = light ? "dawn" : "main";
  app.classList.toggle("mini", mini);
  $("#theme").innerHTML = icon(light ? "moon" : "sun");
  $("#mini").innerHTML = icon(mini ? "expand" : "min");
}
function renderSide() {
  const row = ([id, ic, name]) =>
    '<button data-side="' +
    esc(id) +
    '" class="' +
    (id === filter ? "active " : "") +
    (id === "fav" ? "star" : "") +
    '">' +
    icon(ic) +
    "<span>" +
    esc(name) +
    "</span><small>" +
    pics.filter((a) => match(a, id)).length +
    "</small></button>";
  const tags = unique(pics.flatMap((a) => a.tags));
  const sets = unique(pics.map((a) => a.group).filter(Boolean));
  $("#side").innerHTML =
    "<h3>ライブラリ</h3>" +
    mainRows.map(row).join("") +
    "<h3>配布セット</h3>" +
    sets.map((v) => row(["group:" + v, "folder", v])).join("") +
    "<h3>タグ</h3>" +
    tags.map((t) => row(["tag:" + t, "tag", t])).join("");
}
function go(id) {
  if (editing) postpone(false);
  if (notice === "paused" && id !== "pending") notice = "";
  filter = id;
  $("#term").value = "";
  focusId = -1;
  screen(false);
  render();
  focusList();
}
function begin() {
  if (!pending().length) return;
  if (!editing) {
    if (!paused) {
      queue = pending().map((p) => p.id);
      selection = new Set(queue);
      clearForm();
    }
    editing = true;
    notice = "";
    filter = "new";
    $("#term").value = "";
    lastAnchor = -1;
    focusId = queue[0];
    paused = false;
  }
  screen(!isNarrow());
  render();
  $("#fields").scrollTop = 0;
  focusList();
}
function postpone(shouldRender = true) {
  editing = false;
  paused = true;
  filter = "pending";
  notice = "paused";
  screen(false);
  if (shouldRender) {
    render();
    focusList();
  }
}
function validURL(v) {
  try {
    const u = new URL(v);
    return ["https:", "http:"].includes(u.protocol) && !u.password && !u.username;
  } catch {
    return false;
  }
}
function register() {
  if (!selection.size || !editing) return;
  if (isNarrow() && !front) {
    screen(true);
    return;
  }
  if ($("#newtag").value.trim()) addTags($("#newtag").value);
  const patch = draft();
  if (patch.url && !validURL(patch.url)) return invalid("url", "配布元 URL を確認してください。");
  if ($("#group").checked && !patch.group) return invalid("setName", "配布セット名を入力してください。");
  if ($("#group").checked && $("#same").checked && !patch.url)
    return invalid("url", "規約に使う配布元 URL を入力してください。");
  if (patch.terms && !validURL(patch.terms))
    return invalid("license", "規約ページの URL を確認してください。");
  if (!patch.url && !patch.author && !patch.tags.length && !patch.terms && !patch.memo)
    return invalid("url", "配布元、作者、タグ、規約のどれかを入力してください。");
  if (
    patch.group &&
    pics.some(
      (a) =>
        a.group === patch.group &&
        (a.url !== patch.url ||
          a.author !== patch.author ||
          a.terms !== patch.terms ||
          a.memo !== patch.memo),
    )
  ) {
    return invalid("setName", "同名のセットと出典か規約が違います。別の名前にしてください。");
  }
  const targets = pending().filter((a) => queue.includes(a.id) && selection.has(a.id));
  if (!targets.length) return;
  history.push({
    before: structuredClone(pics),
    ids: [...selection],
    params: patch,
    latest,
    prior: structuredClone(recent),
    same: $("#same").checked,
  });
  for (const a of targets) {
    const tags = unique([...a.tags, ...patch.tags]);
    Object.assign(a, patch, { tags, registered: true });
  }
  if (patch.url && patch.author) {
    const i = recent.findIndex((p) => p.url === patch.url);
    if (i >= 0) recent.splice(i, 1);
    recent.unshift({
      url: patch.url,
      name: patch.group || new URL(patch.url).hostname,
      author: patch.author,
    });
  }
  latest = { n: targets.length, first: targets[0].id };
  selection.clear();
  queue = [];
  paused = false;
  editing = false;
  filter = "new";
  notice = "done";
  focusId = targets[0].id;
  screen(false);
  clearForm();
  render();
  focusList();
  showCursor();
}
function invalid(id, txt) {
  screen(true);
  $("#" + id).focus();
  $("#summary").classList.add("bad");
  $("#summary").textContent = txt;
}
function undo() {
  if (editing || !history.length) return;
  const past = history.pop(),
    d = past.params;
  for (const a of past.before) a.fav = pics[a.id].fav;
  pics.splice(0, pics.length, ...past.before);
  recent.splice(0, recent.length, ...past.prior);
  latest = past.latest;
  paused = false;
  begin();
  selection = new Set(past.ids);
  $("#url").value = d.url;
  $("#author").value = d.author;
  $("#date").value = d.date;
  $("#group").checked = !!d.group;
  $("#setName").value = d.group;
  $("#same").checked = past.same;
  $("#license").value = past.same ? "" : d.terms;
  $("#memo").value = d.memo;
  groupTags = d.tags.slice();
  screen(true);
  render();
  showMsg("登録を取り消しました。入力内容は残っています。");
}

function banner() {
  const n = pending().length;
  const title =
    notice === "new"
      ? "画像を 50 件取り込みました"
      : notice === "done"
        ? latest.n + " 件に登録しました"
        : n + " 件が登録待ちです";
  const description =
    notice === "new"
      ? "海辺の風景セット　·　PNG　·　たった今"
      : notice === "done"
        ? n
          ? "選択しなかった " + n + " 件は「登録待ち」に残しました。"
          : "今回取り込んだ素材すべてに情報を登録しました。"
        : paused
          ? "選択と入力内容を残しています。"
          : "「登録待ち」からいつでも続けられます。";
  const action =
    notice === "new"
      ? "まとめて登録"
      : notice === "done"
        ? "残り " + n + " 件を登録"
        : paused
          ? "登録を再開"
          : "まとめて登録";
  $("#notice").hidden = editing || !notice;
  $("#notice").className = notice;
  $("#notice").innerHTML =
    `<div class="bannericon">${notice === "done" ? icon("sel") : icon("tray")}</div><div class="headline"><strong>${title}</strong><span>${description}</span></div>
 <div class="links">${notice === "new" ? '<button id="defer">あとで</button>' : ""}${notice === "done" ? '<button id="revert">' + icon("undo") + "元に戻す</button>" : ""}
 ${n ? ' <button id="begin" class="solid">' + action + " " + cap("↩") + "</button>" : ""}${notice !== "new" ? '<button id="hide" title="通知を閉じる" aria-label="通知を閉じる">' + icon("x") + "</button>" : ""}</div>`;
}
function render() {
  if (!editing && notice === "" && filter === "pending" && pending().length) notice = "paused";
  app.classList.toggle("editing", editing);
  $("#term").disabled = editing;
  $("#term").placeholder = editing ? "今回取り込んだ素材を表示中" : "名前・タグ・配布元を検索";
  $("#undo").disabled = !history.length || editing;
  $("#details").hidden = editing;
  $("#form").hidden = !editing;
  renderSide();
  if (notice) banner();
  else $("#notice").hidden = true;
  const terms = norm($("#term").value).split(/\s+/);
  visible = editing
    ? queue.map((i) => pics[i])
    : pics.filter(
        (p) =>
          match(p, filter) &&
          terms.every((w) =>
            norm([p.name, p.author, p.url, p.group, p.memo, ...p.tags].join(" ")).includes(w),
          ),
      );
  if (!visible.some((a) => a.id === focusId)) focusId = visible[0]?.id ?? -1;
  $("#results").innerHTML = visible.length
    ? `<div class="tiles">${visible
        .map(
          (a) => `<button data-id="${a.id}" class="media" tabindex="-1" aria-label="${a.name}">
  <div class="poster">${artThumb(a.id)}
  ${editing ? "" : a.fav ? '<span class="fav marked">' + icon("star") + "</span>" : ""}</div>
  ${editing ? '<span class="tick">' + icon("check") + "</span>" : ""}
  <div class="caption"><div class="meta"><b>${a.name}</b>${editing ? "" : a.incoming ? '<small class="' + (a.registered ? "ok" : "waiting") + '">' + (a.registered ? icon("check") + "登録済み" : notice === "new" ? "NEW" : "登録待ち") + "</small>" : ""}</div></div>
  </button>`,
        )
        .join("")}</div>`
    : '<div class="empty">' +
      icon("tray") +
      (filter === "pending" ? "登録待ちはありません" : "該当する素材はありません") +
      '<button data-side="all">すべての素材へ</button></div>';
  $("#results").scrollTop = 0;
  if (editing) {
    $("#recent").innerHTML = recent
      .slice(0, 4)
      .map(
        (v, i) =>
          `<button type="button" data-source="${i}" title="${esc(v.url)}"><strong>${esc(v.author)}</strong><span>${esc(v.name)}</span>${icon("next")}</button>`,
      )
      .join("");
    renderTags();
    updateForm();
  }
  update();
}
function update() {
  for (const tile of all("[data-id]")) {
    const id = +tile.dataset.id,
      marked = editing ? selection.has(id) : id === focusId;
    tile.classList.toggle("picked", marked);
    tile.classList.toggle("cursor", focusId === id);
    tile.setAttribute("aria-pressed", String(marked));
  }
  const allSelected = selection.size === queue.length;
  const head = editing ? "今回の取り込み" : nameOf(filter);
  $("#headingRow").innerHTML =
    `<b>${esc(head)}</b><span>${visible.length} 件</span>${editing ? `<em>${selection.size} 件を選択中</em><button id="every">${allSelected ? "選択を解除" : "すべて選択"}</button>` : pending().length && notice === "" && filter === "pending" ? `<button id="waiting">${icon("time")}登録待ち ${pending().length}</button>` : '<button id="inspect" ' + (item() ? "" : "disabled") + ">" + icon("info") + "詳細 " + cap("⌘ I") + "</button>"}`;
  $("#foot").innerHTML = editing
    ? `<span>${cap("Space")} 選択・解除</span><span class="range">${cap("⇧")} クリックで範囲選択</span><button id="flip">選択を反転</button><button id="next" class="solid">${selection.size} 件に入力 ${icon("next")}</button>`
    : `<span>${cap("↑ ↓ ← →")} 選択</span><span class="range">${cap("⌘ F")} 検索</span>${pending().length ? '<button id="openFoot">' + cap("↩") + (paused ? "登録を再開" : notice === "done" ? "残りを登録" : "まとめて登録") + "</button>" : '<button data-side="new">' + icon("tray") + "今回の取り込み</button>"}`;
  if (editing) updateForm();
  else detail();
}
function detail() {
  const a = item();
  const title = `<div class="ptop"><strong>素材の詳細</strong><button id="closeDetails" aria-label="詳細を閉じる">${cap("Esc")}${icon("x")}</button></div>`;
  if (!a) {
    $("#details").innerHTML = title + '<p class="empty">選択なし</p>';
    return;
  }
  const field = (ic, t, v) =>
    `<div class="record"><label>${icon(ic)}${t}</label><div class="${v ? "" : "none"}">${esc(v || "未登録")}</div></div>`;
  $("#details").innerHTML =
    title +
    `<div class="contents"><div class="poster">${artThumb(a.id)}</div>
 <div class="assetname"><b>${a.name}</b><button id="star" aria-label="お気に入り" class="${a.fav ? "marked" : ""}">${icon("star")}</button></div>
 <div class="attr">PNG　·　3,840 × 2,160　·　画像</div>
 ${!a.registered && (!notice || isNarrow()) ? '<button id="openDetail">' + icon("tray") + "今回の " + pending().length + " 件をまとめて登録 " + cap("↩") + "</button>" : ""}
 ${a.group ? `<button class="setlink" data-side="group:${esc(a.group)}">${icon("folder")}<strong>${esc(a.group)}</strong><span>${pics.filter((p) => p.group === a.group).length} 件</span>${icon("next")}</button>` : ""}
 <div class="record"><label>${icon("tag")}タグ</label>${a.tags.length ? '<div class="dTags">' + a.tags.map((t) => `<button data-side="tag:${esc(t)}">${esc(t)}</button>`).join("") + "</div>" : '<div class="none">未登録</div>'}</div>
 ${field("url", "配布元 URL", a.url)}${field("person", "作者・配布者", a.author)}${field("calendar", "入手日", a.date.replaceAll("-", "/"))}
 <div class="record cond"><label>${icon("shield")}利用条件 <span class="pending">未確認</span></label>${a.terms ? "<div>" + esc(a.terms) + "</div>" : ""}${a.memo ? "<div>" + esc(a.memo) + "</div>" : ""}</div>
 </div>`;
}
function renderTags() {
  $("#chosenTags").innerHTML = groupTags
    .map(
      (t) =>
        `<button type="button" data-remove="${esc(t)}" title="${esc(t)} を外す"><span>${esc(t)}</span>${icon("x")}</button>`,
    )
    .join("");
  const opts = unique([
    "背景",
    "海",
    "夏",
    "風景",
    "旅行",
    "空",
    "夕暮れ",
    "爽やか",
    "イラスト",
    ...pics.flatMap((p) => p.tags),
  ]);
  const text = norm($("#newtag").value);
  $("#options").innerHTML = opts
    .filter((t) => !groupTags.includes(t) && norm(t).includes(text))
    .slice(0, 5)
    .map((t) => `<button type="button" data-add="${esc(t)}">${icon("plus")}<span>${esc(t)}</span></button>`)
    .join("");
  $("#plusTag").disabled = !text;
}
function addTags(text) {
  for (const s of text
    .split(/[,、，\n]/)
    .map((t) => t.trim())
    .filter(Boolean)) {
    if (!groupTags.some((t) => norm(t) === norm(s))) groupTags.push(s);
  }
  $("#newtag").value = "";
  renderTags();
  updateForm();
}
function updateForm() {
  const n = selection.size,
    remaining = queue.length - n,
    d = draft();
  $("#groupFields").hidden = !$("#group").checked;
  $("#off").hidden = $("#group").checked;
  $("#license").hidden = $("#same").checked;
  $("#qty").textContent = n + " 件";
  $("#summary").classList.remove("bad");
  $("#summary").innerHTML = !n
    ? "登録する素材を選んでください。"
    : remaining
      ? `<b>${remaining} 件</b>は「登録待ち」に残ります。`
      : "利用条件は「未確認」のまま記録します。";
  $("#commit").innerHTML = n + " 件に登録 " + cap("⌘ ↩");
  $("#commit").disabled =
    n === 0 || (!d.url && !d.author && !d.tags.length && !d.terms && !d.memo && !$("#newtag").value.trim());
  $("#eg").hidden = !!d.url || !!d.author;
  if ($("#next")) $("#next").disabled = !n;
  $("#close").title = isNarrow() ? "対象を選ぶ" : "あとで登録";
  $("#close").setAttribute("aria-label", $("#close").title);
}
function useSource(i) {
  const s = i < 0 ? sources[0] : recent[i];
  $("#url").value = s.url;
  $("#author").value = s.author;
  if (
    !$("#setName").value ||
    $("#setName").value === sources[0].name ||
    recent.some((a) => a.name === $("#setName").value)
  )
    $("#setName").value = s.name;
  if (pics.some((a) => a.group === s.name && (a.url !== s.url || a.author !== s.author || a.terms || a.memo)))
    $("#setName").value = s.name + " 2";
  $("#recent").hidden = true;
  $("#history").setAttribute("aria-expanded", "false");
  updateForm();
}
function help() {
  dialog.innerHTML = `<h2 id="title">${icon("keyboard")}取り込み直後の操作</h2><p>素材フォルダに画像を 50 件追加したあとの見本です。今回の画像だけが登録対象です。画像をクリックすると対象から外せます。</p>
 <dl>${[
   ["↩", "まとめて登録を開く"],
   ["Space", "選択・解除"],
   ["⌘ A", "全件選択"],
   ["U　T　L", "配布元・タグ・共通の利用条件"],
   ["⌘ ↩", "選択した素材に登録"],
   ["Esc", "あとで登録"],
   ["⌘ Z", "直前の登録を取り消す"],
   ["⇧ ⌘ M", "通常・コンパクトを切り替える"],
 ]
   .map(([k, t]) => `<dt>${cap(k)}</dt><dd>${t}</dd>`)
   .join("")}</dl>
 <p>すべて架空のデータです。実際のフォルダや台帳には接続しません。入力や選択内容はこの画面を再読み込みすると消えます。</p>
 <div><button id="resetHelp">見本に戻す</button><button id="ok" class="solid">閉じる</button></div>`;
  $("#ok").onclick = () => dialog.close();
  $("#resetHelp").onclick = () => location.reload();
  dialog.showModal();
  $("#ok").focus();
}

function toggle(id, range = false) {
  if (!editing) {
    focusId = id;
    update();
    if (isNarrow()) screen(true);
    else focusList();
    return;
  }
  const span =
    range && queue.includes(lastAnchor)
      ? queue.slice(
          Math.min(queue.indexOf(id), queue.indexOf(lastAnchor)),
          Math.max(queue.indexOf(id), queue.indexOf(lastAnchor)) + 1,
        )
      : [id];
  const add = range && lastAnchor !== -1 ? selection.has(lastAnchor) : !selection.has(id);
  for (const i of span) add ? selection.add(i) : selection.delete(i);
  if (!range || lastAnchor === -1) lastAnchor = id;
  focusId = id;
  update();
  focusList();
}
function move(key) {
  const cols = getComputedStyle($(".tiles")).gridTemplateColumns.split(" ").length;
  const next =
    visible[
      visible.findIndex((a) => a.id === focusId) +
        { ArrowLeft: -1, ArrowRight: 1, ArrowUp: -cols, ArrowDown: cols }[key]
    ];
  if (!next) return;
  focusId = next.id;
  update();
  focusList();
  showCursor();
}
function switchMode() {
  mini = !mini;
  paint();
  if (editing) {
    screen(true);
    updateForm();
  } else screen(false);
}
function detailToggle() {
  if (isNarrow()) {
    screen(!front);
    return;
  }
  app.classList.toggle("hideDetail");
}
function toggleAll(all) {
  selection = all ? new Set(queue) : new Set();
  lastAnchor = -1;
  update();
  focusList();
}
function openField(id) {
  if (!editing) begin();
  if (!editing) return;
  screen(true);
  if (id === "memo") {
    $("#group").checked = true;
    updateForm();
  }
  if (id === "tray") {
    focusList();
    return;
  }
  $("#" + id).focus();
}
$("#term").oninput = () => {
  screen(false);
  render();
};
$("#form").oninput = (e) => {
  if (e.target.id === "newtag") renderTags();
  updateForm();
};
$("#form").addEventListener("submit", (e) => {
  e.preventDefault();
  if (!composing) register();
});
$("#form").addEventListener("change", updateForm);
document.addEventListener("click", (e) => {
  const b = e.target.closest("button");
  if (!b || b.disabled || dialog.open || b.closest("dialog")) return;
  const d = b.dataset;
  if (d.side !== undefined) {
    go(d.side);
    return;
  }
  if (d.id !== undefined) {
    toggle(+d.id, e.shiftKey);
    return;
  }
  if (d.source !== undefined) {
    useSource(+d.source);
    return;
  }
  if (d.add !== undefined) {
    addTags(d.add);
    return;
  }
  if (d.remove !== undefined) {
    groupTags = groupTags.filter((t) => t !== d.remove);
    renderTags();
    updateForm();
    return;
  }
  switch (b.id) {
    case "theme":
      light = !light;
      paint();
      break;
    case "mini":
      switchMode();
      break;
    case "help":
      help();
      break;
    case "menu":
      app.classList.toggle("navopen");
      break;
    case "undo":
    case "revert":
      undo();
      break;
    case "reset":
      location.reload();
      break;
    case "begin":
    case "openDetail":
    case "openFoot":
    case "waiting":
      begin();
      break;
    case "defer":
      notice = "";
      render();
      showMsg("「登録待ち」に 50 件を残しました");
      break;
    case "hide":
      notice = "";
      $("#notice").hidden = true;
      update();
      break;
    case "later":
      postpone();
      break;
    case "close":
      if (isNarrow()) {
        screen(false);
        focusList();
      } else postpone();
      break;
    case "next":
      screen(true);
      break;
    case "inspect":
    case "closeDetails":
      detailToggle();
      break;
    case "star":
      if (item()) {
        item().fav = !item().fav;
        render();
      }
      break;
    case "history":
      $("#recent").hidden = !$("#recent").hidden;
      b.setAttribute("aria-expanded", String(!$("#recent").hidden));
      break;
    case "eg":
      useSource(recent.findIndex((p) => p.url === sources[0].url));
      break;
    case "every":
      toggleAll(selection.size !== queue.length);
      break;
    case "flip":
      selection = new Set(queue.filter((i) => !selection.has(i)));
      lastAnchor = -1;
      update();
      focusList();
      break;
    case "plusTag":
      addTags($("#newtag").value);
      $("#newtag").focus();
      break;
  }
});
document.addEventListener("compositionstart", () => (composing = true));
document.addEventListener("compositionend", () => (composing = false));
document.addEventListener("keydown", (e) => {
  if (dialog.open || composing || e.isComposing || e.keyCode === 229 || e.altKey) return;
  const k = e.key,
    up = k.toUpperCase(),
    cmd = e.ctrlKey || e.metaKey,
    typed = e.target.matches("input,textarea");
  const doIt = (fn) => {
    e.preventDefault();
    if (!e.repeat) fn();
  };
  if (cmd && k === "Enter" && editing) return doIt(register);
  if (cmd && e.shiftKey && up === "M") return doIt(switchMode);
  if (k === "Escape")
    return doIt(() => {
      if (app.classList.contains("navopen")) app.classList.remove("navopen");
      else if (!$("#recent").hidden) {
        $("#recent").hidden = true;
        $("#history").setAttribute("aria-expanded", "false");
      } else if (isNarrow() && front) {
        screen(false);
        focusList();
      } else if (editing) postpone();
      else if (typed) focusList();
      else if (notice) {
        notice = "";
        $("#notice").hidden = true;
        update();
      }
    });
  if (typed) {
    if (k === "Enter" && !e.target.matches('textarea, input[type="checkbox"]'))
      doIt(() => {
        if (e.target.id === "newtag") {
          addTags($("#newtag").value);
          $("#newtag").focus();
        } else if (e.target.id === "term") focusList();
        else if (e.target.id === "url") $("#author").focus();
        else if (e.target.id === "author") $("#newtag").focus();
        else e.target.blur();
      });
    return;
  }
  if (cmd) {
    if (up === "Z" && !e.shiftKey) return doIt(undo);
    if (up === "A" && editing) return doIt(() => toggleAll(true));
    if (up === "F" && !editing)
      return doIt(() => {
        screen(false);
        $("#term").select();
      });
    if (up === "I" && !editing) return doIt(detailToggle);
    return;
  }
  if (e.target.matches("button") && ["Enter", " "].includes(k)) return;
  if (k === "Enter" && !editing && pending().length) return doIt(begin);
  if (editing && ["T", "U", "L"].includes(up))
    return doIt(() => openField({ T: "newtag", U: "url", L: "memo" }[up]));
  if (isNarrow() && front) return;
  if (editing && k === "Enter" && isNarrow()) return doIt(() => screen(true));
  if (visible.length && k.startsWith("Arrow")) {
    e.preventDefault();
    move(k);
    return;
  }
  if (editing && k === " ") doIt(() => toggle(focusId, e.shiftKey));
});
function init() {
  paint();
  screen(false);
  clearForm();
  render();
  if (start.includes("select")) {
    begin();
    toggle(4);
    toggle(7);
    screen(false);
    $("#results").blur();
  }
  if (start.includes("empty")) {
    begin();
    screen(true);
  }
  if (start.includes("bulk") || start.includes("done")) {
    begin();
    useSource(0);
    addTags("背景、海、夏");
    $("#same").checked = true;
    $("#memo").value = "クレジット表記は同梱の README を確認。";
    if (!start.includes("all")) {
      toggle(4);
      toggle(7);
    }
    updateForm();
    screen(true);
    $("#fields").scrollTop = 0;
    $("#results").blur();
    if (start.includes("done")) register();
  }
}
init();
