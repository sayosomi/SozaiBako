const DATA = sample.materials();
const START = location.search;
const opts = new URLSearchParams(START),
  $ = (s) => document.querySelector(s),
  items = DATA;
const mq = matchMedia("(prefers-color-scheme: dark)");
const esc = (s) =>
  String(s ?? "").replace(
    /[&<>"']/g,
    (k) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[k],
  );
const ic = (s, cl = "") => '<svg class="' + cl + '" aria-hidden="true"><use href="#i-' + s + '"/></svg>';
const val = (i) => items[i];
const theme = () => {
  document.documentElement.dataset.theme = mode === "auto" ? (mq.matches ? "main" : "dawn") : mode;
  document.querySelectorAll("[data-mode]").forEach((x) => {
    x.classList.toggle("sel", x.dataset.mode === mode);
    x.setAttribute("aria-pressed", x.dataset.mode === mode);
  });
};
let mode = ["main", "dawn"].includes(opts.get("theme")) ? opts.get("theme") : "auto",
  kind = "img",
  picked = [1],
  multi = false,
  edit = false,
  layout = "grid",
  used = false,
  details = false,
  play = null,
  rows = [],
  busy,
  timer;
const view = opts.get("demo"),
  colors = {
    花模様: "foam",
    日常: "iris",
    リアクション: "rose",
    休憩: "iris",
    仕事: "iris",
    ハート: "love",
    雨: "foam",
  };
function notify(s) {
  $("#notice").textContent = s;
  $("#notice").classList.add("show");
  clearTimeout(timer);
  timer = setTimeout(() => $("#notice").classList.remove("show"), 2400);
}
function time(n) {
  n = Math.round(n);
  return Math.floor(n / 60) + ":" + String(Math.floor(n % 60)).padStart(2, "0");
}
function sound(a) {
  return a.cat === "bgm";
}
function tags(a) {
  return (
    '<div class="chipset">' +
    a.tags
      .map(
        (t) =>
          '<button class="tag" data-kind="' +
          esc(t) +
          '"><i style="background:var(--' +
          (colors[t] || "iris") +
          ')"></i>' +
          esc(t) +
          "</button>",
      )
      .join("") +
    "</div>"
  );
}
function star(a) {
  return (
    '<button title="' +
    (a.fav ? "お気に入りから外す" : "お気に入りに追加") +
    '" class="favorite ' +
    (a.fav ? "on" : "") +
    '" data-fav="' +
    a.id +
    '">' +
    ic("star") +
    "</button>"
  );
}
function info(a) {
  return (
    a.name.split(".").pop().toUpperCase() +
    "　·　" +
    (a.dims ? a.dims + " px" : time(a.duration)) +
    "　·　" +
    (a.bytes > 1000000 ? (a.bytes / 1000000).toFixed(1) + " MB" : Math.round(a.bytes / 1000) + " KB")
  );
}
function thumb(a) {
  return '<img src="' + a.src + '" draggable="false" alt="' + esc(a.title) + '">';
}
const navs = [
  [
    "ライブラリ",
    ["all", "stack", "すべての素材"],
    ["fav", "star", "お気に入り"],
    ["recent", "time", "最近使った素材"],
    ["unlinked", "url", "配布元未登録"],
  ],
  [
    "種類",
    ["img", "photo", "イラスト"],
    ["art", "folder", "立ち絵"],
    ["bgm", "music", "BGM"],
    ["fx", "wave", "効果音"],
    ["mic", "mic", "ボイス"],
    ["movie", "fx", "エフェクト"],
  ],
  [
    "タグ",
    ...Object.keys(colors)
      .slice(0, 3)
      .map((t) => [t, "dot", t]),
  ],
];
function members(k) {
  if (k === "all") return items;
  if (k === "recent") return [1, 10, 5, 9, 2].map(val);
  return items.filter((a) =>
    k === "fav" ? a.fav : k === "unlinked" ? !a.url : k === a.cat || a.tags.includes(k),
  );
}
const panel = $("#config"),
  storeKey = "sozaicho:mock:synthetic:v1";
const defs = Object.fromEntries(navs.flatMap((g) => g.slice(1)).map(([k, i, t]) => [k, [i, t]]));
const tagsList = [...new Set(items.flatMap((a) => a.tags))];
for (let t of tagsList) defs[t] = ["dot", t];
const groups = { lib: "ライブラリ", saved: "保存した検索", types: "種類", tags: "タグ" };
const initialSearch = [
  { id: "a", title: "花のモチーフ", cat: "img", q: "花模様", tag: "リアクション" },
  { id: "b", title: "出典待ちのBGM", cat: "bgm", source: "なし" },
];
const initSide = () => ({
  order: Object.keys(groups),
  off: [],
  lib: ["all", "fav", "recent", "unlinked"],
  types: ["img", "art", "bgm", "fx", "mic", "movie"],
  tags: tagsList.slice(),
  hidden: ["art", "movie", ...tagsList.filter((t) => !["日常", "リアクション", "花模様"].includes(t))],
});
const clone = (x) => JSON.parse(JSON.stringify(x));
const actions = {
  global: "呼び出し・非表示",
  focus: "素材を検索",
  save: "検索条件を開く",
  preview: "プレビュー・試聴",
  favorite: "お気に入りを切り替え",
  side: "詳細の表示を切り替え",
  edit: "素材情報を編集",
  multi: "複数選択",
  switch: "コンパクト表示",
  left: "左に移動",
  right: "右に移動",
  up: "上に移動",
  down: "下に移動",
  back: "戻る",
};
const mapKey = {
  ArrowLeft: "←",
  ArrowRight: "→",
  ArrowUp: "↑",
  ArrowDown: "↓",
  Escape: "Esc",
  " ": "Space",
  Enter: "Return",
  Backspace: "⌫",
  Delete: "⌦",
  Tab: "Tab",
};
function binding(key, mod = "", rule = "key") {
  return {
    key,
    code: /^[a-z]$/.test(key) ? "Key" + key.toUpperCase() : key === " " ? "Space" : key,
    mod,
    rule,
  };
}
const emptyKeys = {
  global: binding(" ", "⌃⌥"),
  focus: binding("f", "⌘"),
  save: binding("s", "⇧⌘"),
  preview: binding(" "),
  favorite: binding("s", "", "code"),
  side: binding("i", "⌘"),
  edit: binding("e", "⌘"),
  multi: binding("m", "⇧"),
  switch: binding("m", "⇧⌘"),
  left: binding("ArrowLeft"),
  right: binding("ArrowRight"),
  up: binding("ArrowUp"),
  down: binding("ArrowDown"),
  back: binding("Escape"),
};
const defaultConfig = () => ({ side: initSide(), saved: clone(initialSearch), keys: clone(emptyKeys) });
const isolated = !!opts.get("test") || !!view;
let cfg = defaultConfig(),
  disk = true;
if (!isolated)
  try {
    let c = JSON.parse(localStorage.getItem(storeKey));
    if (c && c.side && c.keys && Array.isArray(c.saved)) cfg = c;
  } catch {
    disk = false;
  }
let activeId = "",
  temp = null,
  workPrefs = null,
  tab = "",
  section = "lib",
  capturing = "",
  editID = "",
  dragging = null;
function persistPrefs() {
  if (isolated) return;
  try {
    localStorage.setItem(storeKey, JSON.stringify(cfg));
    disk = true;
  } catch {
    disk = false;
  }
}
function confirmSetting(msg) {
  persistPrefs();
  notify(disk ? msg : "このブラウザでは、設定は画面を閉じるまで有効です。");
}
const norm = (s) =>
  String(s || "")
    .normalize("NFKC")
    .toLowerCase()
    .trim();
const findSaved = (id) => cfg.saved.find((s) => s.id === id);
function criteria(k) {
  if (k === "all") return {};
  if (k === "fav") return { fav: true };
  if (k === "recent") return { recent: true };
  if (k === "unlinked") return { source: "なし" };
  if (tagsList.includes(k)) return { tag: k };
  return { cat: k };
}
function current() {
  return findSaved(activeId) || temp || criteria(kind);
}
function matches(c, extra = "") {
  const tokens = norm([c.q, extra].join(" ")).split(/\s+/).filter(Boolean);
  return (c.recent ? members("recent") : items).filter((a) => {
    if ((c.cat && a.cat !== c.cat) || (c.tag && !a.tags.includes(c.tag)) || (c.fav && !a.fav)) return false;
    if (c.source && (c.source === "あり") !== !!a.url) return false;
    if (
      (c.review && (a.review || "未確認") !== c.review) ||
      (c.credit && (a.credit || "未確認") !== c.credit)
    )
      return false;
    let str = norm([a.title, a.name, ...a.tags, a.author, a.url, a.note, a.nico].join(" "));
    return tokens.every((t) => str.includes(t));
  });
}
function jump(id) {
  const c = findSaved(id);
  if (!c) return;
  reset();
  kind = "all";
  temp = null;
  activeId = id;
  $("#q").value = "";
  layout = c.layout || (c.cat === "bgm" ? "list" : "grid");
  $("#sort").selectedIndex = c.sort || 0;
  refresh();
}
function labelSet(c) {
  return [
    c.cat && defs[c.cat]?.[1],
    c.q && "「" + c.q + "」",
    c.tag && "#" + c.tag,
    c.source && "配布元" + c.source,
    c.review && "利用条件 " + c.review,
    c.credit && "クレジット " + c.credit,
    c.fav && "お気に入り",
    c.recent && "最近使った素材",
  ].filter(Boolean);
}
function drawFilters() {
  const v = !!(activeId || temp),
    b = $("#summaryFilters");
  b.hidden = !v;
  $("#collection").classList.toggle("less", v);
  if (temp) $("#cat").textContent = "検索結果";
  $("#query").classList.toggle("applied", v);
  b.innerHTML = v
    ? "<div>" +
      labelSet(current())
        .map((x) => "<span>" + esc(x) + "</span>")
        .join("") +
      '</div><button title="条件を編集" data-open="search">' +
      ic("edit") +
      '</button><button title="すべての素材に戻る" data-restore="yes">' +
      ic("x") +
      "</button>"
    : "";
}
function pict(k) {
  const i = defs[k]?.[0] || "save";
  return i === "dot" ? '<i class="dot" style="background:var(--' + (colors[k] || "iris") + ')"></i>' : ic(i);
}
function choices() {
  let s = cfg.side;
  $("#nav").innerHTML =
    s.order
      .filter((g) => !s.off.includes(g))
      .map((g) => {
        const rows =
          g === "saved"
            ? cfg.saved
                .filter((x) => !s.hidden.includes("@" + x.id))
                .map((x) => ({ t: x.title, k: "@" + x.id, count: matches(x).length, id: x.id }))
            : s[g]
                .filter((k) => !s.hidden.includes(k))
                .map((k) => ({ t: defs[k][1], k, count: members(k).length }));
        if (!rows.length && g !== "saved") return "";
        return (
          '<div class="navgroup"><div class="caption">' +
          groups[g] +
          (g === "saved"
            ? '<button title="検索条件を追加" data-open="new">' + ic("plus") + "</button>"
            : "") +
          "</div>" +
          rows
            .map(({ t, k, count, id }) => {
              const active = id ? id === activeId : !temp && !activeId && kind === k;
              return (
                "<button " +
                (id ? 'data-saved="' + esc(id) + '"' : 'data-kind="' + esc(k) + '"') +
                ' title="' +
                esc(t) +
                '" class="navrow ' +
                (active ? "active " : "") +
                (k === "fav" ? "fav" : id ? "bookmark" : "") +
                '" ' +
                (!count && g === "types" ? "disabled" : "") +
                ">" +
                pict(k) +
                "<b>" +
                esc(t) +
                "</b>" +
                (g !== "tags" && k !== "recent" && (count || id) ? "<span>" + count + "</span>" : "") +
                "</button>"
              );
            })
            .join("") +
          "</div>"
        );
      })
      .join("") || '<button class="navrow" data-open="side">表示項目を選択</button>';
}
const cmd = (key, title, icon, cl = "plain", attrs = "") =>
  '<button type="button" class="' +
  cl +
  '" data-cmd="' +
  key +
  '" ' +
  attrs +
  ">" +
  (icon ? ic(icon) : "") +
  title +
  "</button>";
const topbar = (t) =>
  '<div class="ctop"><h2 id="ctitle" tabindex="-1" autofocus>' +
  t +
  "</h2>" +
  cmd("cancel", "", "x", "ib", 'aria-label="閉じる"') +
  "</div>";
function showConfig(html) {
  panel.innerHTML = html;
  if (!panel.open) panel.showModal();
}
function openBox(name) {
  if (name === "search" || name === "new") return searchBox(name === "new");
  workPrefs = clone(cfg);
  tab = name;
  capturing = "";
  section = workPrefs.side.order[0];
  showSettings();
}
function showSettings() {
  panel.className = "prefs";
  showConfig(
    topbar("設定") +
      '<div class="ptabs">' +
      cmd("sidebar", "サイドバー", "side", tab === "side" ? "on" : "") +
      cmd("shortcuts", "ショートカット", "keyboard", tab === "keys" ? "on" : "") +
      '</div><div id="prefbody"></div><div class="cfoot">' +
      cmd("reset", "標準に戻す", "undo", "quiet") +
      '<span class="msg" aria-live="polite"></span>' +
      cmd("cancel", "キャンセル") +
      cmd("commit", "完了", null, "primary") +
      "</div>",
  );
  if (tab === "side") sidePrefs();
  else keyPrefs();
}
function sidePrefs() {
  let s = workPrefs.side,
    body = $("#prefbody"),
    left = $("#catopts")?.scrollTop || 0,
    right = $("#rowopts")?.scrollTop || 0;
  function prefRow(scope, k, i, all) {
    const parent = scope === "order",
      arr = parent ? s.off : s.hidden,
      shown = !arr.includes(k),
      t = parent
        ? groups[k]
        : k.startsWith("@")
          ? workPrefs.saved.find((x) => x.id === k.slice(1)).title
          : defs[k][1];
    return (
      '<div class="prefrow ' +
      (parent && k === section ? "current" : "") +
      '" draggable="true" data-scope="' +
      scope +
      '" data-index="' +
      i +
      '">' +
      ic("grip", "grip") +
      '<input type="checkbox" aria-label="' +
      esc(t) +
      'を表示" ' +
      (shown ? "checked" : "") +
      ' data-toggle="' +
      esc(k) +
      '"><button type="button" class="prefname" title="' +
      esc(t) +
      '" data-choose="' +
      esc(k) +
      '">' +
      (parent ? "" : pict(k)) +
      "<b>" +
      esc(t) +
      '</b></button><div class="moves">' +
      cmd("up", "", "up", "ib", 'title="上へ移動" ' + (i === 0 ? "disabled" : "")) +
      cmd("down", "", "chev", "ib", 'title="下へ移動" ' + (i === all.length - 1 ? "disabled" : "")) +
      "</div></div>"
    );
  }
  const content = section === "saved" ? workPrefs.saved.map((x) => "@" + x.id) : s[section];
  body.innerHTML =
    '<p class="lede">表示する項目にチェックを入れ、ドラッグか矢印で順番を変えられます。</p><div class="twolists"><div><h3>グループ</h3><div class="prefList" id="catopts">' +
    s.order.map((k, i, l) => prefRow("order", k, i, l)).join("") +
    "</div></div><div><h3>" +
    groups[section] +
    'の項目</h3><div class="prefList" id="rowopts">' +
    (content.map((k, i, l) => prefRow(section, k, i, l)).join("") ||
      '<p class="lede">登録した検索条件がここに並びます。</p>') +
    '</div></div></div><p class="help">' +
    ic("info") +
    "非表示にしても、素材や保存した検索は残ります。</p>";
  $("#catopts").scrollTop = left;
  $("#rowopts").scrollTop = right;
}
function move(group, from, to) {
  const lst = group === "saved" ? workPrefs.saved : workPrefs.side[group];
  if (to < 0 || to >= lst.length || from === to) return;
  lst.splice(to, 0, lst.splice(from, 1)[0]);
  sidePrefs();
}
panel.addEventListener("dragstart", (e) => {
  let r = e.target.closest("[data-index]");
  if (!r) return;
  dragging = { scope: r.dataset.scope, from: Number(r.dataset.index) };
  e.dataTransfer.effectAllowed = "move";
  e.dataTransfer.setData("text/plain", "並べ替え");
});
panel.addEventListener("dragover", (e) => {
  let r = e.target.closest("[data-index]");
  if (!dragging || r?.dataset.scope !== dragging.scope) return;
  e.preventDefault();
  panel.querySelectorAll(".target").forEach((x) => x.classList.remove("target"));
  r.classList.add("target");
});
panel.addEventListener("drop", (e) => {
  e.preventDefault();
  let r = e.target.closest("[data-index]");
  if (dragging && r?.dataset.scope === dragging.scope) move(dragging.scope, dragging.from, +r.dataset.index);
  dragging = null;
  panel.querySelectorAll(".target").forEach((x) => x.classList.remove("target"));
});
panel.addEventListener("dragend", () => {
  dragging = null;
  panel.querySelectorAll(".target").forEach((x) => x.classList.remove("target"));
});
const textField = (key, title, value, placeholder, limit = 100) =>
  "<label>" +
  title +
  '<input autocomplete="off" spellcheck="false" name="' +
  key +
  '" value="' +
  esc(value) +
  '" maxlength="' +
  limit +
  '" placeholder="' +
  placeholder +
  '"></label>';
const pickField = (key, title, value, options) =>
  "<label>" +
  title +
  '<select name="' +
  key +
  '"><option value="">すべて</option>' +
  options
    .map(
      ([k, v]) =>
        "<option " + (k === value ? "selected" : "") + ' value="' + esc(k) + '">' + esc(v) + "</option>",
    )
    .join("") +
  "</select></label>";
const named = (values) => values.map((k) => [k, k]);
function searchBox(fresh) {
  tab = "search";
  panel.className = "findbox";
  capturing = "";
  editID = fresh ? "" : activeId;
  let c = fresh ? {} : clone(current());
  if (!fresh) c.q = [c.q, $("#q").value].filter(Boolean).join(" ");
  showConfig(
    topbar(editID ? "保存した検索を編集" : "検索条件") +
      '<form id="criteria"><div class="inside">' +
      textField("title", "保存名", c.title, "例　出典待ちのBGM", 32) +
      textField("q", "キーワード", c.q, "素材名・作者・メモ・配布元など") +
      '<div class="pairs">' +
      pickField(
        "cat",
        "種類",
        c.cat,
        navs[1].slice(1).map(([k, i, t]) => [k, t]),
      ) +
      pickField("tag", "タグ", c.tag, named(tagsList)) +
      pickField("source", "配布元の記録", c.source, named(["あり", "なし"])) +
      pickField("review", "利用条件", c.review, named(["未確認", "確認済み", "要再確認"])) +
      pickField("credit", "クレジット", c.credit, named(["未確認", "必須", "任意", "不要"])) +
      '<div class="boxes"><label><input type="checkbox" name="fav" ' +
      (c.fav ? "checked" : "") +
      '>お気に入りのみ</label><label><input type="checkbox" name="recent" ' +
      (c.recent ? "checked" : "") +
      ">最近使った素材のみ</label></div></div>" +
      '<div class="matchline">' +
      ic("search") +
      '<strong id="hits"></strong><span>すべての条件に合う素材を表示</span></div><p class="msg" role="alert"></p></div>' +
      '<div class="cfoot">' +
      (editID ? cmd("del", "削除", "trash", "quiet danger") : cmd("cancel", "キャンセル", null, "quiet")) +
      '<div class="space"></div>' +
      (editID ? cmd("duplicate", "別名で保存") : cmd("applyfilter", "絞り込む")) +
      cmd("savefilter", editID ? "更新" : "検索を保存", "save", "primary") +
      "</div></form>",
  );
  $("#criteria").oninput = () => {
    refreshHits();
    setMsg("");
  };
  $("#criteria").onsubmit = (e) => {
    e.preventDefault();
    saveSearch("savefilter");
  };
  refreshHits();
}
function readSearch() {
  let c = Object.fromEntries(new FormData($("#criteria")));
  for (let k in c) c[k] = c[k].trim();
  c.recent = !!c.recent;
  c.fav = !!c.fav;
  c.sort = $("#sort").selectedIndex;
  c.layout = c.cat === "bgm" ? "list" : c.cat === "img" && kind === "bgm" ? "grid" : layout;
  return c;
}
function refreshHits() {
  $("#hits").textContent = matches(readSearch()).length + " 件が一致";
}
function setMsg(t) {
  let m = $("#config .msg");
  if (m) m.textContent = t;
}
function saveSearch(action) {
  const c = readSearch();
  if (action === "applyfilter") {
    reset();
    activeId = "";
    temp = c;
    kind = "all";
    layout = c.layout;
    $("#q").value = "";
    panel.close();
    refresh();
    return;
  }
  const id = action === "duplicate" ? "" : editID;
  if (!c.title) {
    setMsg("検索に名前を付けてください。");
    $("#criteria [name=title]").focus();
    return;
  }
  if (cfg.saved.some((x) => norm(x.title) === norm(c.title) && x.id !== id)) {
    setMsg("別の名前を入力してください。");
    $("#criteria [name=title]").focus();
    return;
  }
  c.id = id || "s" + Date.now();
  if (id) cfg.saved[cfg.saved.findIndex((x) => x.id === id)] = c;
  else cfg.saved.push(c);
  cfg.side.off = cfg.side.off.filter((g) => g !== "saved");
  cfg.side.hidden = cfg.side.hidden.filter((k) => k !== "@" + c.id);
  panel.close();
  jump(c.id);
  document.querySelector('[data-saved="' + c.id + '"]')?.scrollIntoView({ block: "nearest" });
  confirmSetting("「" + c.title + "」を保存しました");
}
function deleteSaved() {
  cfg.saved = cfg.saved.filter((s) => s.id !== editID);
  cfg.side.hidden = cfg.side.hidden.filter((k) => k !== "@" + editID);
  panel.close();
  change("all");
  confirmSetting("検索条件を削除しました。素材は残っています。");
}

function prettyKey(b) {
  if (!b) return "未設定";
  let k = mapKey[b.key] || b.key.toUpperCase();
  if (b.rule === "code") k = mapKey[b.code] || b.code.replace(/^Key|^Digit/, "");
  return [b.mod, k].filter(Boolean).join(" ");
}
function sameBind(b, c) {
  if (!b || !c || b.mod !== c.mod) return false;
  return b.rule !== c.rule
    ? b.key === c.key || b.code === c.code
    : b.rule === "code"
      ? b.code === c.code
      : b.key === c.key;
}
function clash(key, b) {
  return Object.keys(actions).find((k) => key !== k && sameBind(b, workPrefs.keys[k]));
}
function hints() {
  const b = cfg.keys,
    sh = (k) => prettyKey(b[k]);
  $("#hint").textContent = sh("focus");
  $("[data-act=side]").title = "詳細の表示切替（" + sh("side") + "）";
  $("#query").title = "検索条件（" + sh("save") + "）";
  $("#compact").title = "コンパクト表示の見本（" + sh("switch") + "）";
  const ks = document.querySelectorAll(".legends kbd");
  ks[0].textContent =
    ["up", "down", "left", "right"]
      .filter((k) => b[k])
      .map(sh)
      .join(" ") || "未設定";
  ks[1].textContent = sh("preview");
  ks[2].textContent = sh("side");
  ks.forEach((x) => (x.title = x.textContent));
}
function keyPrefs() {
  const prev = $("#tableKeys")?.scrollTop || 0;
  const keys = workPrefs.keys;
  $("#prefbody").innerHTML =
    '<p class="lede">キー欄を選んで新しいキーを押すと、割り当てを変更できます。</p><div class="modeInfo"><span>' +
    ic("keyboard") +
    "<strong>文字</strong>配列を変えても同じ文字</span><span>" +
    ic("grip") +
    "<strong>位置</strong>同じ場所のキー</span></div>" +
    '<div class="keytable"><div class="keyrow labelrow"><span>操作</span><span>ショートカット</span><span>配列変更時の基準</span><span></span></div><div id="tableKeys">' +
    Object.entries(actions)
      .map(([id, t]) => {
        let b = keys[id],
          hot = capturing === id;
        return (
          '<div class="keyrow ' +
          (hot ? "recording" : "") +
          '"><span>' +
          t +
          (id === "global" ? "<em>全体</em>" : "") +
          "</span>" +
          '<button class="keycap" data-bind="' +
          id +
          '" title="割り当てを変更" aria-label="' +
          t +
          " " +
          esc(prettyKey(b)) +
          '">' +
          (hot
            ? "キーを押す…"
            : b
              ? [...b.mod]
                  .concat([prettyKey({ ...b, mod: "" })])
                  .map((k) => "<kbd>" + esc(k) + "</kbd>")
                  .join("")
              : "未設定") +
          "</button>" +
          '<div class="seg">' +
          ["key", "code"]
            .map(
              (r, i) =>
                '<button data-rule="' +
                r +
                '" data-bid="' +
                id +
                '" aria-pressed="' +
                (b?.rule === r) +
                '" ' +
                (!b ? "disabled" : "") +
                ">" +
                ["文字", "位置"][i] +
                "</button>",
            )
            .join("") +
          "</div>" +
          '<div class="moves">' +
          cmd(
            "clearKey",
            "",
            "x",
            "ib",
            'data-k="' + id + '" title="割り当てを解除" ' + (!b ? "disabled" : ""),
          ) +
          cmd("resetKey", "", "undo", "ib", 'data-k="' + id + '" title="初期値に戻す"') +
          "</div></div>"
        );
      })
      .join("") +
    '</div></div><p class="help">' +
    ic("info") +
    "この見本ではブラウザ内だけで反応します。グローバルホットキーは設定のみです。</p>";
  $("#tableKeys").scrollTop = prev;
  if (capturing) {
    const button = $('[data-bind="' + capturing + '"]');
    button.focus({ preventScroll: true });
    button.scrollIntoView({ block: "nearest" });
  }
}
function setKey(id, b) {
  let collision = clash(id, b);
  if (collision) {
    setMsg("「" + actions[collision] + "」と重複しています");
    return;
  }
  workPrefs.keys[id] = b;
  capturing = "";
  setMsg("");
  keyPrefs();
}
const modifiers = (e) =>
  (e.ctrlKey ? "⌃" : "") + (e.altKey ? "⌥" : "") + (e.shiftKey ? "⇧" : "") + (e.metaKey ? "⌘" : "");
function record(e) {
  e.preventDefault();
  e.stopPropagation();
  if (e.repeat || ["Shift", "Control", "Alt", "Meta", "CapsLock", "Fn", "AltGraph"].includes(e.key)) return;
  if (e.key === "Escape" && !modifiers(e)) {
    capturing = "";
    setMsg("");
    keyPrefs();
    return;
  }
  if (!e.code || ["Dead", "Process", "Unidentified", "Tab"].includes(e.key)) {
    setMsg("別のキーをお試しください");
    return;
  }
  if (capturing === "global" && !e.ctrlKey && !e.altKey && !e.metaKey) {
    setMsg("全体の呼び出しには ⌘・⌥・⌃ のいずれかも押してください");
    return;
  }
  let rule = workPrefs.keys[capturing]?.rule || "key";
  setKey(capturing, {
    mod: modifiers(e),
    key: e.key.length === 1 ? e.key.toLowerCase() : e.key,
    code: e.code,
    rule,
  });
}
function doSetting(e) {
  const n = e.target.closest("button");
  if (!n) return;
  const d = n.dataset,
    r = n.closest("[data-index]");
  if (d.bind) {
    capturing = capturing === d.bind ? "" : d.bind;
    setMsg(capturing ? "Esc でキャンセル" : "");
    keyPrefs();
    return;
  }
  if (d.rule) {
    setKey(d.bid, { ...workPrefs.keys[d.bid], rule: d.rule });
    return;
  }
  if (d.choose) {
    if (r.dataset.scope === "order") {
      section = d.choose;
      sidePrefs();
      $("#rowopts").scrollTop = 0;
    } else r.querySelector("input").click();
    return;
  }
  switch (d.cmd) {
    case "cancel":
      panel.close();
      break;
    case "sidebar":
    case "shortcuts":
      tab = d.cmd === "sidebar" ? "side" : "keys";
      capturing = "";
      showSettings();
      break;
    case "clearKey":
      setKey(d.k, null);
      break;
    case "resetKey":
      setKey(d.k, emptyKeys[d.k]);
      break;
    case "up":
    case "down": {
      const to = +r.dataset.index + (d.cmd === "up" ? -1 : 1);
      move(r.dataset.scope, +r.dataset.index, to);
      panel
        .querySelector('[data-scope="' + r.dataset.scope + '"][data-index="' + to + '"]')
        ?.scrollIntoView({ block: "nearest" });
      break;
    }
    case "reset":
      capturing = "";
      if (tab === "side") {
        workPrefs.side = initSide();
        section = "lib";
      } else workPrefs.keys = clone(emptyKeys);
      showSettings();
      setMsg("「完了」で初期設定を反映します");
      break;
    case "commit":
      cfg = workPrefs;
      capturing = "";
      panel.close();
      choices();
      hints();
      confirmSetting("設定を保存しました");
      break;
    case "del":
      n.dataset.cmd = "reallydel";
      n.textContent = "削除を確定";
      break;
    case "reallydel":
      deleteSaved();
      break;
    case "savefilter":
    case "applyfilter":
    case "duplicate":
      saveSearch(d.cmd);
      break;
  }
}
panel.addEventListener("click", doSetting);
panel.addEventListener("change", (e) => {
  const t = e.target.dataset.toggle;
  if (!t) return;
  let a = e.target.closest("[data-index]").dataset.scope === "order" ? "off" : "hidden";
  const s = workPrefs.side;
  s[a] = s[a].filter((k) => k !== t);
  if (!e.target.checked) s[a].push(t);
});
panel.addEventListener("close", () => {
  capturing = "";
  dragging = null;
});
function keyAction(e, extend = false) {
  let mod = modifiers(e);
  if (extend) mod = mod.replace("⇧", "");
  const found = Object.keys(actions).filter((id) => {
    let b = cfg.keys[id];
    return (
      b &&
      b.mod === mod &&
      (b.rule === "code" ? e.code === b.code : b.key === (e.key.length === 1 ? e.key.toLowerCase() : e.key))
    );
  });
  return found.length > 1 ? "ambiguous" : found[0];
}
document.addEventListener("keydown", (e) => {
  if (e.isComposing || e.keyCode === 229) return;
  if (panel.open) {
    if (capturing) record(e);
    return;
  }
  let action = keyAction(e);
  if ($("#preview").open) {
    if (["preview", "back"].includes(action)) {
      e.preventDefault();
      $("#preview").close();
    }
    return;
  }
  if (e.target.matches("input,select,textarea,[contenteditable=true]")) {
    if (e.key === "Escape" && e.target.id === "q") {
      act("clear");
      $("#q").blur();
    }
    if (e.key === "Enter" && e.target.id === "q") $("#collection").focus();
    return;
  }
  if (!action && e.shiftKey) {
    const k = keyAction(e, true);
    if (["left", "right", "up", "down"].includes(k)) action = k;
  }
  if (!action) return;
  e.preventDefault();
  if (action === "ambiguous") {
    notify("配列変更により割り当てが重複しています。キー設定をご確認ください。");
    return;
  }
  if (action === "back") {
    if (edit && !guard()) act("cancel");
    else if (multi && !edit) act("multi");
    else if (activeId || temp) {
      if (!edit) change("all");
    }
    return;
  }
  if (action === "side") {
    act("side");
    return;
  }
  if (edit || (e.repeat && !["left", "right", "up", "down"].includes(action))) return;
  switch (action) {
    case "focus":
      $("#q").focus();
      return;
    case "save":
      openBox("search");
      return;
    case "preview":
      viewItem();
      return;
    case "favorite":
      if (picked.length) {
        let on = selected().some((a) => !a.fav);
        selected().forEach((a) => (a.fav = on));
        refresh();
      }
      return;
    case "edit":
      if (picked.length) {
        $("#window").classList.remove("closed");
        act("edit");
      }
      return;
    case "switch":
      $("#compact").click();
      return;
    case "multi":
      act("multi");
      return;
    case "global":
      notify("グローバル呼び出しは割り当ての見本です。");
      return;
  }
  const cols = layout === "list" ? 1 : $("#window").classList.contains("closed") ? 4 : 3;
  const step = { left: -1, right: 1, up: -cols, down: cols }[action];
  if (step && rows.length) {
    let i = rows.findIndex((a) => a.id === picked.at(-1));
    i = Math.max(0, Math.min(rows.length - 1, i + step));
    const range = e.shiftKey && !cfg.keys[action]?.mod.includes("⇧");
    if (!range) multi = false;
    pick(rows[i].id, false, range);
    $('[data-item="' + rows[i].id + '"]').scrollIntoView({ block: "nearest" });
  }
});
function setupCustom() {
  if (view === "saved") jump("a");
  if (view === "search") {
    jump("a");
    openBox("search");
  }
  if (view === "keys" || view === "side") {
    openBox(view);
    if (view === "side") {
      section = "types";
      sidePrefs();
    }
  }
}

function filter() {
  const s = $("#q").value.trim();
  rows = matches(current(), s);
  if ($("#sort").selectedIndex === 1) rows.sort((a, b) => a.title.localeCompare(b.title, "ja"));
  if ($("#sort").selectedIndex === 2) rows.sort((a, b) => b.fav - a.fav);
  $("#order").textContent = $("#sort").value;
  $("#hint").hidden = !!s;
  $('[data-act="clear"]').hidden = !s;
  if (!edit) {
    picked = picked.filter((id) => rows.some((r) => r.id === id));
    if (!picked.length && rows.length && !multi) picked = [rows[0].id];
  }
  $("#cat").textContent = activeId ? current().title : defs[kind]?.[1] || kind;
  drawFilters();
  $("#amt").textContent = rows.length + " 件";
}
function wave(a) {
  const progress = a.id === play ? 0.34 : 0;
  return (
    '<svg class="wave" viewBox="0 0 288 30" preserveAspectRatio="none">' +
    a.heights
      .map((n, i) => {
        const h = Math.max(1.5, Math.pow(n, 1.32) * 29);
        return (
          '<rect class="' +
          (i / 96 < progress ? "played" : "") +
          '" x="' +
          i * 3 +
          '" y="' +
          (30 - h) / 2 +
          '" width="1.95" height="' +
          h +
          '" rx=".85"/>'
        );
      })
      .join("") +
    "</svg>"
  );
}
function player(a) {
  return (
    '<button class="player" title="再生表示の見本（音声なし）" data-play="' +
    a.id +
    '">' +
    ic(a.id === play ? "pause" : "play") +
    "</button>"
  );
}
function tile(a) {
  const active = picked.includes(a.id),
    sel = active ? " picked" : "",
    tick = multi ? '<span class="tick">' + (active ? ic("check") : "") + "</span>" : "";
  if (layout === "grid")
    return (
      '<div class="tile' +
      sel +
      (sound(a) ? " music" : "") +
      '" data-item="' +
      a.id +
      '"><div class="pic checker">' +
      (sound(a) ? '<div style="width:73%">' + wave(a) + "</div>" : thumb(a)) +
      star(a) +
      tick +
      '</div><div class="name"><span>' +
      esc(a.title) +
      "</span></div></div>"
    );
  return (
    '<div class="media' +
    sel +
    (sound(a) ? " music" : "") +
    '" data-item="' +
    a.id +
    '">' +
    tick +
    (sound(a) ? player(a) : '<div class="pic checker">' + thumb(a) + "</div>") +
    '<div class="pad"><div class="rowtop"><span>' +
    esc(a.title) +
    '</span><div class="time">' +
    (sound(a) ? (play === a.id ? time(a.duration * 0.34) + " / " : "") + time(a.duration) : "PNG") +
    "</div></div>" +
    (sound(a) ? wave(a) : '<div class="small">' + esc(a.name) + "</div>") +
    "</div>" +
    star(a) +
    "</div>"
  );
}
function collection() {
  $("#collection").innerHTML = rows.length
    ? '<div class="' + (layout === "grid" ? "cards" : "table") + '">' + rows.map(tile).join("") + "</div>"
    : '<div class="empty">' + ic("search") + "該当する素材はありません</div>";
  $("#summary").textContent = picked.length + " 件を選択";
  $("#multi").classList.toggle("active", multi);
  $("#multi").innerHTML = ic("sel") + (multi ? "選択を終了" : "複数選択");
  document
    .querySelectorAll("[data-layout]")
    .forEach((el) => el.classList.toggle("sel", el.dataset.layout === layout));
}
function status(a) {
  const status = a.review || "未確認";
  return (
    '<span class="status ' + (status === "確認済み" ? "done" : "") + '"><i></i>' + esc(status) + "</span>"
  );
}
const pair = (k, v) => '<div class="detailrow"><span>' + k + "</span><div>" + v + "</div></div>";
function origin(a) {
  return a.url
    ? '<span class="link">' +
        esc(a.url) +
        "</span>" +
        (a.origin === "候補" ? '<span class="status">候補</span>' : "")
    : '<span class="small">未登録</span>';
}
function renderInfo(a) {
  const pictured = sound(a)
    ? '<div class="pic preview visual">' +
      wave(a) +
      '<div class="flex audiofoot">' +
      player(a) +
      "<span>" +
      time(a.id === play ? a.duration * 0.34 : 0) +
      " / " +
      time(a.duration) +
      "</span></div></div>"
    : '<div class="pic checker preview">' +
      thumb(a) +
      '<button title="拡大表示" data-act="preview">' +
      ic("expand") +
      "</button></div>";
  return (
    '<div class="detailTitle"><h2>素材の詳細</h2><button class="plain" data-act="edit">' +
    ic("edit") +
    '編集</button></div><div class="scroll">' +
    pictured +
    '<div class="title"><h2>' +
    esc(a.title) +
    "</h2>" +
    star(a) +
    '</div><div class="small">' +
    info(a) +
    "</div>" +
    tags(a) +
    '<section class="block"><div class="infoLabel"><h3>出典</h3></div>' +
    pair("配布ページ", origin(a)) +
    pair("作者", esc(a.author || "未入力")) +
    (a.nico ? pair("作品 ID", esc(a.nico)) : "") +
    '</section><section class="block"><button class="btline" data-act="lic" aria-expanded="' +
    details +
    '">利用条件<span class="flex">' +
    status(a) +
    ic(details ? "chev" : "next") +
    "</span></button>" +
    (details
      ? '<div class="expanded">' +
        pair("規約ページ", origin({ url: a.terms })) +
        pair("収益化", esc(a.biz || "未確認")) +
        pair("改変", esc(a.change || "未確認")) +
        pair("クレジット", esc(a.credit || "未確認")) +
        pair("親作品登録", esc(a.tree || "未確認")) +
        (a.label ? pair("表記文", esc(a.label)) : "") +
        (a.date ? pair("確認日", esc(a.date)) : "") +
        '<button class="link" style="margin-top:11px" data-act="rights">' +
        ic("edit") +
        "利用条件を編集</button></div>"
      : '<div class="cond">' +
        (a.review === "確認済み"
          ? "収益化　" + esc(a.biz || "未確認") + "　 · 　表記　" + esc(a.credit || "未確認")
          : "収益化・改変・クレジット・親作品登録") +
        "</div>") +
    "</section>" +
    '<section class="block"><div class="infoLabel"><h3>メモ</h3></div><div class="copy">' +
    esc(a.note || "未入力") +
    "</div></section>" +
    '<section class="block"><button class="btline" data-act="history">使用作品<span class="flex small">未登録 ' +
    ic(used ? "chev" : "next") +
    "</span></button>" +
    (used ? '<p class="small" style="margin-top:8px">この見本には使用履歴がありません。</p>' : "") +
    "</section></div>"
  );
}
function mini(a) {
  return '<div class="mini checker">' + (sound(a) ? ic("music") : thumb(a)) + "</div>";
}
const selected = () => picked.map(val);
function shared(k) {
  let values = new Set(selected().map((a) => a[k] || ""));
  return values.size === 1 ? [...values][0] : "";
}
const box = (k, label, placeholder = "", area = false) =>
  '<label class="field">' +
  label +
  (area
    ? '<textarea spellcheck="false" rows="2" name="' +
      k +
      '" placeholder="' +
      placeholder +
      '">' +
      esc(shared(k)) +
      "</textarea>"
    : '<input name="' +
      k +
      '" autocomplete="off" spellcheck="false" value="' +
      esc(shared(k)) +
      '" placeholder="' +
      placeholder +
      '">') +
  "</label>";
function dropdown(k, label, options) {
  let list = ["未確認", ...options],
    v = shared(k) || "未確認";
  if (picked.length > 1) {
    list.unshift("変更しない");
    v = "変更しない";
  }
  return (
    '<label class="field">' +
    label +
    '<select name="' +
    k +
    '">' +
    list.map((opt) => "<option " + (v === opt ? "selected" : "") + ">" + opt + "</option>").join("") +
    "</select></label>"
  );
}
function editor() {
  const many = picked.length > 1;
  const intro = many
    ? '<div class="minis">' + selected().map(mini).join("") + "</div>"
    : '<div class="inter">' +
      mini(val(picked[0])) +
      '<div class="file"><strong>' +
      esc(val(picked[0]).title) +
      '</strong><span title="' +
      esc(val(picked[0]).name) +
      '">' +
      esc(val(picked[0]).name) +
      "</span></div></div>";
  return (
    '<div class="detailTitle"><h2>' +
    (many ? picked.length + "件をまとめて編集" : "素材情報を編集") +
    '</h2><button class="plain" data-act="cancel" title="閉じる">' +
    ic("x") +
    "</button></div>" +
    '<form class="scroll form" id="form">' +
    intro +
    '<div class="tabs"><button type="button" aria-pressed="true" data-sub="basic">基本情報</button><button type="button" aria-pressed="false" data-sub="rules">利用条件</button></div>' +
    '<div id="basic">' +
    (many
      ? '<div class="explain">変更した項目だけを、選択中の素材に反映します。</div>'
      : box("title", "表示名")) +
    box("url", "配布ページのURL", many ? "複数のURL（変更しない）" : "https://…") +
    box("note", "メモ", many ? "変更しない" : "ひとことメモ", true) +
    '<section class="block"><h3>出典の詳細</h3>' +
    box("author", "作者", "名前") +
    box("nico", "ニコニコ作品 ID", "im… / nc…") +
    "</section></div>" +
    '<div id="rules" hidden>' +
    box("terms", "規約ページのURL", "https://…") +
    '<div class="pair">' +
    dropdown("biz", "収益化", ["可", "条件付き", "不可"]) +
    dropdown("change", "改変", ["可", "条件付き", "不可"]) +
    dropdown("credit", "クレジット", ["必須", "任意", "不要"]) +
    dropdown("tree", "親作品登録", ["必須", "任意", "不要"]) +
    "</div>" +
    box("label", "クレジット表記文", "投稿時に使う表記", true) +
    '<div class="pair">' +
    dropdown("review", "確認状態", ["確認済み", "要再確認"]) +
    box("date", "確認日", "年/月/日") +
    '</div></div><p class="small reminder">見本への変更は再読み込みで戻ります。</p></form>' +
    '<div class="footbtns"><button class="plain" data-act="cancel">キャンセル</button><button class="primary" data-act="apply">' +
    (many ? picked.length + "件に反映" : "反映") +
    "</button></div>"
  );
}
function editTab(id) {
  $("#basic").hidden = id !== "basic";
  $("#rules").hidden = id !== "rules";
  document
    .querySelectorAll("[data-sub]")
    .forEach((x) => x.setAttribute("aria-pressed", x.dataset.sub === id));
  $("#form").scrollTop = 0;
}
function inspector() {
  let list = selected();
  $("#info").innerHTML = edit
    ? editor()
    : picked.length > 1
      ? '<div class="detailTitle"><h2>' +
        picked.length +
        '件を選択中</h2></div><div class="scroll"><div class="minis">' +
        list.map(mini).join("") +
        '</div><button data-act="edit" class="primary" style="height:34px;width:100%">' +
        ic("edit") +
        'まとめて編集</button><p class="small" style="margin-top:12px">同じ配布元の素材は、URLや利用条件を一度に記録できます。</p></div>'
      : picked.length
        ? renderInfo(list[0])
        : '<div class="empty">' + ic("stack") + "素材を選択してください</div>";
  busy = false;
  if (edit) {
    const f = $("#form");
    f.oninput = (e) => {
      e.target.dataset.changed = "yes";
      busy = true;
    };
    f.onsubmit = (e) => {
      e.preventDefault();
      act("apply");
    };
  }
}
function refresh() {
  choices();
  filter();
  collection();
  inspector();
  hints();
}
function reset() {
  edit = busy = multi = used = details = false;
  play = null;
  picked = [];
  $("#collection").scrollTop = 0;
}
function change(k) {
  activeId = "";
  temp = null;
  reset();
  kind = k;
  layout = k === "bgm" ? "list" : "grid";
  $("#q").value = "";
  refresh();
}
function pick(id, add = false, range = false) {
  if (!rows.some((r) => r.id === id)) return;
  if (range && picked.length) {
    const a = rows.findIndex((i) => i.id === picked[0]),
      b = rows.findIndex((i) => i.id === id);
    picked = rows.slice(Math.min(a, b), Math.max(a, b) + 1).map((a) => a.id);
    multi = true;
  } else if (add || multi) {
    multi = true;
    picked = picked.includes(id) ? picked.filter((i) => i !== id) : [...picked, id];
  } else picked = [id];
  play = null;
  edit = used = details = false;
  collection();
  inspector();
}
function toggleAudio(id) {
  if (multi || picked[0] !== id) {
    multi = false;
    pick(id);
  }
  play = play === id ? null : id;
  collection();
  inspector();
  notify("試聴中の表示です。音声は再生されません。");
}
function viewItem() {
  const a = selected()[0];
  if (!a || multi) return;
  if (sound(a)) {
    toggleAudio(a.id);
    return;
  }
  $("#preview").innerHTML =
    '<div class="detailTitle"><h2>' +
    esc(a.title) +
    '</h2><button title="閉じる" data-act="close">' +
    ic("x") +
    '</button></div><div class="checker pic">' +
    thumb(a) +
    "</div>";
  $("#preview").showModal();
}
function persist() {
  let changes = {};
  for (const x of $("#form").elements)
    if (x.dataset.changed === "yes" && x.value !== "変更しない") changes[x.name] = x.value.trim();
  if (changes.title === "") {
    notify("表示名を入力してください");
    return;
  }
  for (let a of selected()) {
    if ("url" in changes) a.origin = changes.url ? "入力" : "未登録";
    if (
      !("review" in changes) &&
      Object.keys(changes).some((k) => ["url", "terms", "author"].includes(k)) &&
      a.review === "確認済み"
    )
      a.review = "要再確認";
    Object.assign(a, changes);
  }
  const n = picked.length;
  edit = false;
  busy = false;
  refresh();
  notify(n + "件の見本に反映しました。再読み込みで元に戻ります。");
}
function act(cmd) {
  switch (cmd) {
    case "home":
      change("img");
      break;
    case "works":
    case "footage":
      location.href = cmd + ".html";
      break;
    case "clear":
      $("#q").value = "";
      refresh();
      $("#q").focus();
      break;
    case "multi":
      multi = !multi;
      if (!multi) picked = picked.slice(0, 1);
      edit = false;
      refresh();
      break;
    case "edit":
    case "rights":
      edit = true;
      inspector();
      if (cmd === "rights") editTab("rules");
      break;
    case "cancel":
      edit = false;
      inspector();
      break;
    case "apply":
      persist();
      break;
    case "lic":
    case "history": {
      const offset = $(".scroll").scrollTop;
      if (cmd === "lic") details = !details;
      else used = !used;
      inspector();
      $(".scroll").scrollTop = offset;
      if (details) $('#info [data-act="rights"]').scrollIntoView({ block: "nearest" });
      if (used) $(".scroll").scrollTop = $(".scroll").scrollHeight;
      break;
    }
    case "side":
      $("#window").classList.toggle("closed");
      break;
    case "preview":
      viewItem();
      break;
    case "close":
      $("#preview").close();
      break;
  }
}
function guard() {
  if (!busy) return false;
  notify("編集中です。「反映」または「キャンセル」を選んでください。");
  return true;
}
document.addEventListener("click", (e) => {
  if (e.target.closest("#config")) return;
  const n = e.target.closest("button,[data-item]");
  if (!n) return;
  const d = n.dataset;
  if (d.mode) {
    mode = d.mode;
    theme();
    return;
  }
  if (d.sub) {
    editTab(d.sub);
    return;
  }
  if (!["cancel", "apply", "side", "close"].includes(d.act) && guard()) return;
  if (d.open) {
    openBox(d.open);
    return;
  }
  if (d.saved) {
    jump(d.saved);
    return;
  }
  if (d.restore) {
    change("all");
    return;
  }
  if (d.act) {
    act(d.act);
    return;
  }
  if (d.kind) {
    change(d.kind);
    return;
  }
  if (d.layout) {
    layout = d.layout;
    collection();
    return;
  }
  if (d.fav != null) {
    const a = val(+d.fav);
    a.fav = !a.fav;
    refresh();
    return;
  }
  if (d.play != null) {
    toggleAudio(+d.play);
    return;
  }
  if (d.item != null) {
    pick(+d.item, e.metaKey || e.ctrlKey, e.shiftKey);
  }
});
$("#collection").ondblclick = (e) => {
  if (!multi && !edit && !e.target.closest("button") && e.target.closest("[data-item]")) viewItem();
};
$("#sort").onchange = () => {
  filter();
  collection();
};
$("#q").oninput = () => {
  if (guard()) return;
  reset();
  refresh();
};
$("#q").onfocus = () => {
  if (guard()) $("#q").blur();
};
mq.addEventListener("change", theme);
theme();
if (view === "music") {
  kind = "bgm";
  layout = "list";
  picked = [10];
  play = 10;
}
if (view === "batch") {
  picked = [0, 1, 2];
  multi = true;
  edit = true;
}
if (view === "license") {
  picked = [2];
  edit = true;
}
refresh();
if (view === "license" || view === "batch") editTab("rules");
setupCustom();
if (opts.has("test")) {
  /*TEST*/
}
