const DATA = sample.works();
const START = location.search;
const opts = new URLSearchParams(START),
  $ = (s) => document.querySelector(s),
  items = DATA.items,
  library = DATA.lib;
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
const panel = document.querySelector("#config");
let mode = ["main", "dawn"].includes(opts.get("theme")) ? opts.get("theme") : "auto";
const platforms = {
  y: { name: "YouTube", ic: "yt" },
  n: { name: "ニコニコ", ic: "nico" },
  x: { name: "X", ic: "twit" },
};
const groups = { lib: "ライブラリ", todo: "整理する", sites: "投稿先", saved: "保存した検索" };
const defs = {
  all: ["work", "すべての作品"],
  fav: ["star", "お気に入り"],
  multi: ["stack", "複数の版あり"],
  missing: ["archive", "編集データ未登録"],
  empty: ["time", "履歴未登録"],
  pending: ["shield", "利用条件を確認"],
  csv: ["doc", "CSV あり"],
  ...Object.fromEntries(Object.entries(platforms).map(([k, p]) => [k, [p.ic, p.name]])),
};
const initSide = () => ({
  order: Object.keys(groups),
  off: [],
  lib: ["all", "fav", "multi"],
  todo: ["missing", "empty", "pending", "csv"],
  sites: ["y", "n", "x"],
  hidden: ["csv"],
});
const initialSearch = [
  { id: "film", title: "撮影映像あり", typ: "撮影映像" },
  { id: "reuse", title: "BGM あり", typ: "BGM" },
];
const q = $("#q"),
  list = $("#collection"),
  info = $("#info"),
  win = $("#window"),
  modal = $("#preview"),
  sort = $("#sort"),
  sheet = $("#sheet"),
  popup = $("#popup");
let layout = "grid",
  kind = "all",
  selected = 15,
  rows = [],
  toast,
  detail = false,
  site = "n",
  oldScroll = 0,
  playing = 0;
const byId = (id) => items.find((w) => w.id === Number(id)),
  cur = () => byId(selected),
  versions = (w) => [w, ...w.variants],
  used = (w) => w.used.map((i) => library[i]),
  pname = (k) => platforms[k].name;
const clock = (n) => Math.floor(Math.round(n) / 60) + ":" + String(Math.round(n) % 60).padStart(2, "0"),
  date = (w) => w.day.replaceAll("-", "/"),
  res = (w) => w.w + " × " + w.h;
const cover = (w) => w.frames[w.cover],
  allSites = (w) => Object.keys(platforms).filter((k) => w.dest.includes(k)),
  siteIcon = (k) => ic(platforms[k].ic);
const iconFor = {
  撮影映像: "film",
  BGM: "music",
  合成音声: "mic",
  効果音: "wave",
  イラスト: "photo",
  写真: "camera",
};
const isChecked = (w, k, s) => !!w.checked[k]?.includes(s),
  pending = (w, s) =>
    w.used.filter((i) => (s ? !isChecked(w, i, s) : allSites(w).some((t) => !isChecked(w, i, t))));
const btn = (a, t, i = "", cl = "", attr = "") =>
  `<button class="${cl}" data-act="${a}" ${attr}>${i ? ic(i) : ""}${t}</button>`;
const img = (src, alt = "") => `<img draggable="false" src="${src}" alt="${esc(alt)}">`;
const stamp = (text, done = false) => `<span class="status ${done ? "done" : ""}"><i></i>${text}</span>`;
const star = (w) =>
  btn(
    "favorite",
    "",
    "star",
    "favorite " + (w.favorite ? "on" : ""),
    `data-id="${w.id}" title="お気に入りを切り替え" aria-pressed="${w.favorite}"`,
  );
const pictogram = (m) =>
  `<span class="art ${m.type === "イラスト" ? "cutout" : m.pic ? "still" : m.type === "BGM" ? "tune" : m.type === "効果音" ? "sound" : "other"}">${m.pic ? img(m.pic) : ic(iconFor[m.type] || "doc")}</span>`;
const favicon = (a) =>
  btn(
    "asset",
    pictogram(a) + `<span>${esc(a.name)}</span><small>${a.type}</small>`,
    "",
    "assetMini",
    `data-k="${a.id}"`,
  );
function notify(t) {
  clearTimeout(toast);
  $("#notice").textContent = t;
  $("#notice").classList.add("show");
  toast = setTimeout(() => $("#notice").classList.remove("show"), 2200);
}
const clone = (x) => JSON.parse(JSON.stringify(x));
const actions = {
  global: "呼び出し・非表示",
  focus: "作品を検索",
  save: "検索条件を開く",
  preview: "プレビュー",
  favorite: "お気に入りを切り替え",
  ng: "作品の詳細に移動",
  side: "詳細の表示を切り替え",
  edit: "作品情報を編集",
  multi: "作品を追加",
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
  ng: binding("Enter"),
  side: binding("i", "⌘"),
  edit: binding("e", "⌘"),
  multi: binding("n", "⇧⌘"),
  switch: binding("m", "⇧⌘"),
  left: binding("ArrowLeft"),
  right: binding("ArrowRight"),
  up: binding("ArrowUp"),
  down: binding("ArrowDown"),
  back: binding("Escape"),
};
const defaultConfig = () => ({ side: initSide(), saved: clone(initialSearch), keys: clone(emptyKeys) });
let cfg = defaultConfig();
function confirmSetting(msg) {
  notify(msg);
}
let activeId = "",
  temp = null,
  workPrefs = null,
  tab = "",
  section = "lib",
  capturing = "",
  editID = "",
  dragging = null;
const norm = (s) =>
  String(s || "")
    .normalize("NFKC")
    .toLowerCase()
    .trim();
const findSaved = (id) => cfg.saved.find((s) => s.id === id);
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
                (k === "fav" ? "fav" : id ? "bookmark" : k === "empty" ? "hist" : k) +
                '" ' +
                (!count && g === "types" ? "disabled" : "") +
                ">" +
                pict(k) +
                "<b>" +
                esc(t) +
                "</b>" +
                (g !== "tags" && k !== "recent" && true ? "<span>" + count + "</span>" : "") +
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
    "非表示にしても、作品や保存した検索は残ります。</p>";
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
      textField("title", "保存名", c.title, "例　撮影映像を使った作品", 32) +
      textField("q", "キーワード", c.q, "作品名・使用素材・ファイル名・メモ") +
      '<div class="pairs">' +
      pickField(
        "state",
        "登録状況",
        c.state,
        ["multi", "missing", "empty", "pending", "csv"].map((k) => [k, defs[k][1]]),
      ) +
      pickField(
        "dest",
        "投稿先",
        c.dest,
        Object.entries(platforms).map(([k, v]) => [k, v.name]),
      ) +
      pickField(
        "typ",
        "使用した素材",
        c.typ,
        named([...new Set(Object.values(library).map((t) => t.type))]),
      ) +
      '<div class="boxes"><label><input type="checkbox" name="star" ' +
      (c.star ? "checked" : "") +
      ">お気に入りのみ</label></div></div>" +
      '<div class="matchline">' +
      ic("search") +
      '<strong id="hits"></strong><span>すべての条件に合う作品を表示</span></div><p class="msg" role="alert"></p></div>' +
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
  c.sort = $("#sort").selectedIndex;
  c.layout = layout;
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
  confirmSetting("検索条件を削除しました。作品は残っています。");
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
      confirmSetting("この画面に反映しました");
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

function criteria(k) {
  return k === "all" ? {} : k === "fav" ? { star: true } : platforms[k] ? { dest: k } : { state: k };
}
function current() {
  return findSaved(activeId) || temp || criteria(kind);
}
function matches(c, extra = "") {
  const terms = norm([extra, c.q].join(" ")).split(/\s+/).filter(Boolean);
  return items.filter((w) => {
    if (
      (c.star && !w.favorite) ||
      (c.dest && !w.dest.includes(c.dest)) ||
      (c.typ && !used(w).some((m) => m.type === c.typ))
    )
      return false;
    if (
      (c.state === "multi" && !w.variants.length) ||
      (c.state === "missing" && w.project) ||
      (c.state === "empty" && w.used.length) ||
      (c.state === "pending" && !pending(w).length) ||
      (c.state === "csv" && !w.subs.some((s) => s.endsWith(".csv")))
    )
      return false;
    let text = norm(
      [
        w.title,
        w.note,
        w.day,
        w.project,
        ...w.subs,
        ...versions(w).map((v) => v.name),
        ...used(w).flatMap((m) => [m.name, m.file, m.credit, m.type]),
        ...allSites(w).map(pname),
      ].join(" "),
    );
    return terms.every((t) => text.includes(t));
  });
}
function members(k) {
  return matches(criteria(k));
}
function reset() {
  detail = false;
  selected = -1;
  list.scrollTop = 0;
  oldScroll = 0;
}
function change(k) {
  reset();
  kind = k;
  activeId = "";
  temp = null;
  q.value = "";
  refresh();
}
function jump(id) {
  let c = findSaved(id);
  if (!c) return;
  change("all");
  activeId = id;
  selected = -1;
  layout = c.layout || "grid";
  sort.selectedIndex = c.sort || 0;
  refresh();
}
function poster(w, large = false) {
  return `<div class="cover ${w.w / w.h < 1.55 ? "vertical" : ""}">${w.w / w.h < 1.55 ? img(cover(w)) : ""}${img(cover(w), w.title)}<span class="duration">${clock(w.dur)}</span>${w.variants?.length && !large ? `<span class="version" title="完成動画 ${versions(w).length} 本">${ic("stack")} ${versions(w).length}</span>` : ""}</div>`;
}
function artwork(w) {
  const platforms = allSites(w)
    .map((k) => `<span title="${pname(k)}">${siteIcon(k)}</span>`)
    .join("");
  return `<div role="option" aria-selected="${selected === w.id}" tabindex="-1" class="artwork ${selected === w.id ? "chosen" : ""}" data-work="${w.id}">${poster(w)}${star(w)}<div class="captionline"><b title="${esc(w.title)}">${esc(w.title)}</b><div class="subline"><time title="ファイル更新日">${date(w)}</time><div class="dest">${platforms}</div></div></div><div class="record">${w.project ? "編集データあり" : "編集データ未登録"}<br>${w.used.length ? "使用素材 " + w.used.length + " 件" : "履歴未登録"}</div></div>`;
}
function headRow(t, r) {
  return `<div class="hrow"><h3>${t}</h3>${r || ""}</div>`;
}
function vButton(v) {
  return `<button class="render" data-act="preview" data-vid="${v.id}" title="${esc(v.name)}"><div class="miniMovie">${img(cover(v))}${ic("play")}</div><span><b>${esc(v.label)}</b><small>${res(v)}　${v.name.split(".").pop().toUpperCase()}</small></span><time>${clock(v.dur)}</time>${ic("next")}</button>`;
}
function inspector(w) {
  let n = pending(w).length;
  const group = w.used.length
    ? used(w).slice(0, 3).map(favicon).join("") +
      (w.used.length > 3 ? btn("detail", "ほか " + (w.used.length - 3) + " 件", "", "moreLink") : "")
    : `<div class="emptyHistory">履歴未登録${w.possible.length ? "　使用候補 " + w.possible.length + " 件" : ""}</div>`;
  const files = w.subs
    .map(
      (n) =>
        `<div class="attached" title="${esc(n)}">${ic(n.endsWith(".srt") ? "cc" : n.endsWith(".jpg") ? "photo" : "doc")}<span>${esc(n)}</span></div>`,
    )
    .join("");
  info.innerHTML = `<div class="detailTitle"><h2>作品の詳細</h2>${btn("edit", "編集", "edit", "plain")}</div><div class="scroll"><div class="wname"><h2>${esc(w.title)}</h2>${star(w)}</div>
 <div class="wday">${date(w)} 更新</div>
 <div class="section">${headRow("完成動画 <em>" + versions(w).length + " 本</em>", btn("version", "版を追加", "plus", "smalllink"))}${versions(w).map(vButton).join("")}</div>
 <div class="section">${headRow("編集データ", btn("project", w.project ? "変更" : "保管先を登録", w.project ? "edit" : "plus", "smalllink"))}
 <button class="project" data-act="project">${ic("archive")}<span>${w.project ? esc(w.project) : "Resolve プロジェクト"}</span>${w.project ? ic("check") : stamp("未登録")}</button>${files}</div>
 <div class="section">${headRow("使用素材" + (w.used.length ? " <em>" + w.used.length + " 件</em>" : ""), btn("detail", "一覧を見る" + ic("next"), "", "smalllink"))}${group}</div>
 ${w.note ? `<div class="section">${headRow("制作メモ")}<p class="memo">${esc(w.note)}</p></div>` : ""}</div>
 <div class="openCheck">${btn("detail", "公開前チェック" + (n ? "　未確認 " + n + " 件" : ""), "clipboard", "primary")}</div>`;
}
function refresh() {
  const c = current();
  rows = matches(c, q.value).sort((a, b) =>
    sort.selectedIndex === 2
      ? a.title.localeCompare(b.title, "ja")
      : (sort.selectedIndex ? -1 : 1) * (b.day.localeCompare(a.day) || a.id - b.id),
  );
  if (!detail && !rows.some((w) => w.id === selected)) {
    selected = rows[0]?.id ?? -1;
    if (cur() && !cur().dest.includes(site)) site = cur().dest[0] || "y";
  }
  let w = cur();
  if (!w) detail = false;
  win.classList.toggle("details", detail);
  $(".bar").hidden = detail;
  list.hidden = detail;
  sheet.hidden = !detail;
  choices();
  $("#cat").textContent = activeId ? c.title : temp ? "検索結果" : defs[kind][1];
  $("#amt").textContent = rows.length + " 件";
  $("#order").textContent = sort.selectedOptions[0].textContent;
  $("#summary").textContent = detail ? "使用素材 " + w.used.length + " 件" : "操作見本";
  $("#hint").hidden = !!q.value;
  $("[data-act=clear]").hidden = !q.value;
  $("#query").classList.toggle("applied", !!(activeId || temp));
  document.querySelectorAll("[data-layout]").forEach((b) => {
    b.classList.toggle("sel", layout === b.dataset.layout);
    b.setAttribute("aria-pressed", String(b.classList.contains("sel")));
  });
  let f = $("#summaryFilters");
  f.hidden = detail || !(activeId || temp);
  if (!f.hidden)
    f.innerHTML = `<div><span>${esc([c.q, defs[c.state]?.[1], c.typ, defs[c.dest]?.[1], c.star ? "お気に入り" : ""].filter(Boolean).join("　") || "条件なし")}</span></div><button data-open="search">${ic("edit")}条件を編集</button><button data-act="all" title="絞り込みを解除">${ic("x")}</button>`;
  if (detail) {
    showDetail(w);
    return;
  }
  list.className = layout === "grid" ? "wall" : "lines";
  list.innerHTML = rows.length
    ? rows.map(artwork).join("")
    : `<div class="blank">${ic("search")}一致する作品がありません${btn("all", "すべての作品に戻る", "", "plain")}</div>`;
  if (w) inspector(w);
  else info.innerHTML = '<div class="blank">一覧から作品を選択</div>';
}
function enter() {
  if (!cur()) return;
  if (!detail) oldScroll = list.scrollTop;
  detail = true;
  win.classList.remove("closed");
  if (!cur().dest.includes(site)) site = cur().dest[0] || "y";
  refresh();
  sheet.scrollTop = 0;
}
function leave() {
  if (!detail) return;
  detail = false;
  refresh();
  list.scrollTop = oldScroll;
  reveal();
}
function reveal() {
  $(".artwork.chosen")?.scrollIntoView({ block: "nearest", inline: "nearest" });
}
function credit(w, s) {
  return (
    w.custom[s] ??
    [
      ...new Set(
        used(w)
          .map((m) => m.credit)
          .filter(Boolean),
      ),
    ].join("\n")
  );
}
function parentIds(w) {
  return [
    ...new Set(
      used(w)
        .map((m) => m.parent)
        .filter(Boolean),
    ),
  ];
}
function materialRow(w, m, candidate = false) {
  let known = isChecked(w, m.id, site);
  return `<div class="assetLine"><button data-act="asset" data-k="${m.id}" class="inspectAsset">${pictogram(m)}<div><strong>${esc(m.name)}</strong><small>${esc(m.type)}</small></div></button>
 ${candidate ? btn("use", "使用を確定", "check", "plain", `data-k="${m.id}"`) + btn("skip", "", "x", "ib", `data-k="${m.id}" title="候補から外す"`) : btn("asset", stamp(known ? "確認済み" : "未確認", known) + ic("next"), "", "verdict", `data-k="${m.id}"`)}</div>`;
}
function showDetail(w) {
  let unknown = pending(w, site),
    ids = parentIds(w),
    rec = w.records[site] || {};
  let head = `<div class="detailBack">${btn("back", "作品一覧", "back", "smalllink")}${btn("edit", "作品を編集", "edit", "plain")}</div>
 <div class="hero"><button data-act="preview" title="完成動画をプレビュー">${poster(w, true)}</button><div><h1>${esc(w.title)}</h1><p>${date(w)} 更新　·　完成動画 ${versions(w).length} 本</p>
 <div class="filesLine">${versions(w)
   .map((v) => btn("preview", esc(v.label), "play", "plain", `data-vid="${v.id}"`))
   .join("")}</div></div></div>`;
  sheet.innerHTML =
    head +
    `<div class="materials">${headRow("使用素材 <em>" + w.used.length + " 件</em>", btn("addAsset", "素材を追加", "plus", "plain"))}
 ${
   w.used.length
     ? used(w)
         .map((m) => materialRow(w, m))
         .join("")
     : '<div class="emptyHistory">履歴未登録　完成動画だけでも保管できます。</div>'
 }</div>
 ${w.possible.length ? `<div class="candidates">${headRow("使用候補 <em>" + w.possible.length + " 件</em>", "<small>最終版で使った素材だけを確定</small>")}${w.possible.map((k) => materialRow(w, library[k], true)).join("")}</div>` : ""}`;
  info.innerHTML = `<div class="detailTitle"><h2>公開前チェック</h2><span class="demo">操作見本</span></div><div class="scroll assessment">
 <div class="channels">${Object.keys(platforms)
   .map((s) =>
     btn(
       "channel",
       pname(s),
       platforms[s].ic,
       site === s ? "on" : "",
       `data-site="${s}" aria-pressed="${site === s}"`,
     ),
   )
   .join("")}</div>
 <div class="review">${headRow("利用条件", w.used.length ? stamp(unknown.length ? "未確認 " + unknown.length + " 件" : "全件確認済み", !unknown.length) : "")}
 ${unknown.map((k) => btn("asset", esc(library[k].name) + ic("next"), "shield", "checkitem", `data-k="${k}"`)).join("") || `<p class="memo">${w.used.length ? "この投稿先の確認記録がそろっています。" : "使用素材の履歴が未登録です。"}</p>`}</div>
 <div class="section">${headRow("クレジット案", btn("copy", "コピー", "cp", "smalllink", 'data-part="text"'))}
 <textarea id="credit" aria-label="クレジット案" placeholder="必要な表記を入力">${esc(credit(w, site))}</textarea>
 <div class="rebuild">${btn("rebuild", "素材の表記から作り直す", "undo", "smalllink")}</div></div>
 ${site === "n" ? `<div class="section">${headRow("親作品 ID の候補", ids.length ? btn("copy", "コピー", "cp", "smalllink", 'data-part="id"') : "")}<div class="parents">${ids.map((k) => "<code>" + esc(k) + "</code>").join("") || "登録なし"}${ids.length ? "<small>ファイル名から抽出</small>" : ""}</div></div>` : ""}
 <div class="section">${headRow("投稿記録", btn("record", rec.day || rec.url ? "編集" : "記録する", "edit", "smalllink"))}
 <div class="postrow">${siteIcon(site)}${pname(site)}<span>${esc(rec.day?.replaceAll("-", "/") || (rec.url ? "URL 登録済み" : "未登録"))}</span></div>${rec.url ? `<p class="memo">${esc(rec.url)}</p>` : ""}</div>
 <p class="footnote">使用素材や確認状況は見本です。実際の利用条件は配布元で確認してください。</p></div>`;
  $("#credit").oninput = (e) => (w.custom[site] = e.target.value);
}

function dialog(title, content, ok = "", onok = null, extra = "") {
  popup.innerHTML = `<div class="popupTitle"><h2 tabindex="-1" autofocus id="pophead">${esc(title)}</h2>${btn("dismiss", "", "x", "ib", 'type="button" title="閉じる"')}</div><form class="inside fields">${content}${ok ? `<div class="buttons">${extra}<button type="button" data-act="dismiss" class="plain">キャンセル</button><button class="primary">${ok}</button></div>` : ""}</form>`;
  popup.setAttribute("aria-labelledby", "pophead");
  popup.querySelectorAll("[data-act]").forEach((b) => (b.type = "button"));
  popup.querySelector("form").onsubmit = (e) => {
    e.preventDefault();
    if (!onok) return;
    const f = new FormData(e.currentTarget);
    if (onok(Object.fromEntries(f), f) === false) return;
    popup.close();
    refresh();
  };
  if (!popup.open) popup.showModal();
  popup.scrollTop = 0;
}
function field(name, label, value = "", hint = "", type = "text") {
  return `<label>${label}<input name="${name}" type="${type}" value="${esc(value)}" placeholder="${esc(hint)}" autocomplete="off"></label>`;
}
function area(k, label, v) {
  return `<label>${label}<textarea name="${k}" maxlength="1600">${esc(v)}</textarea></label>`;
}
function checks(w) {
  return `<div class="choices">${Object.keys(platforms)
    .map(
      (s) =>
        `<label><input type="checkbox" name="where" value="${s}" ${w.dest.includes(s) ? "checked" : ""}>${pname(s)}</label>`,
    )
    .join("")}</div>`;
}
function edit(w, add = false) {
  dialog(
    add ? "完成動画から作品を追加" : "作品情報を編集",
    `<p class="lede">${esc(w.name)}</p>` +
      textField("title", "作品名", w.title, "タイトル", 100) +
      '<h3 class="fieldtitle">投稿先・投稿予定</h3>' +
      checks(w) +
      area("memo", "制作メモ", w.note) +
      '<p class="footnote">この見本での変更は再読み込みで元に戻ります。</p>',
    add ? "作品を追加" : "反映する",
    (d, f) => {
      if (!d.title.trim()) {
        popup.querySelector("input[name=title]").focus();
        return false;
      }
      w.title = d.title.trim();
      w.note = d.memo.trim();
      w.dest = f.getAll("where").join("");
      if (add) {
        items.unshift(w);
        change("all");
        selected = w.id;
      }
      if (!w.dest.includes(site)) site = w.dest[0] || "y";
    },
  );
}
function remaining() {
  return DATA.extras.filter((v) => !items.some((w) => versions(w).some((j) => j.id === v.id)));
}
function addMovie(asVersion) {
  let avail = remaining();
  dialog(
    asVersion ? "書き出した版を追加" : "作品を追加",
    `<p class="lede">${asVersion ? "「" + esc(cur().title) + "」にまとめる動画を選びます。" : "完成動画を選ぶだけで登録できます。編集データや使用素材はあとで追加できます。"}</p><p class="small">Deliver の候補（見本）</p>` +
      (avail
        .map((w) =>
          btn(
            asVersion ? "newVersion" : "newWork",
            poster(w, true) +
              "<div><strong>" +
              esc(w.name) +
              "</strong><small>" +
              res(w) +
              "　" +
              clock(w.dur) +
              "</small></div>" +
              ic("next"),
            "",
            "popupRow",
            `data-id="${w.id}"`,
          ),
        )
        .join("") || '<p class="memo">見本の候補はすべて登録されています。</p>'),
  );
}
function addAsset() {
  let w = cur(),
    available = Object.values(library).filter((m) => !w.used.includes(m.id) && !w.possible.includes(m.id));
  dialog(
    "使用素材を追加",
    `<p class="lede">最終版に残った素材を選びます。合成済みの背景やモデルも名前で登録できます。</p><div class="picklist">${available.map((m) => btn("use", pictogram(m) + "<div><strong>" + esc(m.name) + "</strong><small>" + m.type + "</small></div>" + ic("plus"), "", "popupRow", `data-k="${m.id}"`)).join("")}</div><div class="section">${textField("other", "名前で追加", "", "例　nizima ACTION!! の背景")}</div>`,
    "追加する",
    (d) => {
      let name = d.other.trim();
      if (!name) {
        popup.querySelector("input").focus();
        return false;
      }
      let id = "local" + Date.now();
      library[id] = { id, name, type: "その他", file: name, credit: "" };
      w.used.push(id);
    },
  );
}
function asset(k) {
  let w = cur(),
    m = library[k],
    linked = items.filter((other) => other.used.includes(k)),
    actual = w.used.includes(k);
  let others = linked
    .map((v) =>
      btn(
        "openRelated",
        poster(v, true) +
          "<div><strong>" +
          esc(v.title) +
          "</strong><small>" +
          date(v) +
          (v === w ? "　選択中" : "") +
          "</small></div>" +
          ic("next"),
        "",
        "popupRow",
        `data-id="${v.id}"`,
      ),
    )
    .join("");
  dialog(
    "素材の使用履歴",
    `<div class="popupRow">${pictogram(m)}<div><strong>${esc(m.name)}</strong><small>${esc(m.file)}</small></div></div>
 <div class="section">${headRow("使用した作品 <em>" + linked.length + " 件</em>")}<div class="picklist related">${others || '<p class="memo">使用確定前の候補です。</p>'}</div></div>
 ${actual ? `<div class="section"><h3>この作品での利用条件</h3><label class="checkrow"><input type="checkbox" name="checked" ${isChecked(w, k, site) ? "checked" : ""}>${pname(site)} 向けの条件を確認済みにする</label><p class="memo">確認状態の操作見本です。実際の利用許可を示すものではありません。</p></div>` : ""}`,
    actual ? "反映する" : "使用を確定",
    (d) => {
      if (!actual) {
        w.possible = w.possible.filter((v) => v !== k);
        w.used.push(k);
      } else w.checked[k] = (w.checked[k] || "").replace(site, "") + (d.checked ? site : "");
    },
    actual ? btn("unuse", "候補に戻す", "", "gone", `data-k="${k}"`) : "",
  );
}
function postLog(w) {
  let rec = w.records[site] || {};
  dialog(
    pname(site) + " の投稿記録",
    field("day", "投稿日", rec.day || "", "", "date") +
      field("url", "投稿 URL", rec.url || "", "https://…", "url") +
      area("credit", "実際に使ったクレジット", rec.credit ?? credit(w, site)) +
      '<p class="footnote">この画面内の記録です。外部への投稿は行いません。</p>',
    "記録する",
    (d) => {
      w.records[site] = d;
      if (!w.dest.includes(site)) w.dest += site;
    },
  );
}
async function copyText(t) {
  if (!t.trim()) return notify("コピーする内容がありません");
  try {
    await navigator.clipboard.writeText(t);
    notify("コピーしました");
  } catch {
    dialog("テキストをコピー", area("text", "⌘ C でコピーできます", t));
    popup.querySelector("textarea").select();
  }
}
function preview(v) {
  if (!v) return;
  modal.innerHTML = `<div class="detailTitle"><h2>${esc(v.name)}</h2>${btn("closepreview", "", "x", "ib", 'title="閉じる"')}</div><div class="previewShot">${img(cover(v))}</div><div class="pbar">${btn("play", "", "play", "ib", 'title="静止画を順番に表示"')}<input aria-label="プレビュー位置" type="range" min="0" max="5" step="1" value="${v.cover}"><span>6 場面のプレビュー　／　${clock(v.dur)}</span></div>`;
  const range = modal.querySelector("input");
  range.oninput = () => ($(".previewShot img").src = v.frames[+range.value]);
  modal.showModal();
}
function stop() {
  clearInterval(playing);
  playing = 0;
  if ($(".pbar button")) $(".pbar button").innerHTML = ic("play");
}
function play() {
  if (playing) return stop();
  const r = modal.querySelector("input");
  r.value = 0;
  r.oninput();
  $(".pbar button").innerHTML = ic("pause");
  playing = setInterval(() => {
    if (+r.value === 5) return stop();
    r.value = Number(r.value) + 1;
    r.oninput();
  }, 525);
}
modal.onclose = stop;
document.addEventListener("visibilitychange", () => {
  if (document.hidden) stop();
});
function act(a, d = {}) {
  let w = cur(),
    k = d.k;
  switch (a) {
    case "assets":
      location.href = "materials.html";
      break;
    case "footage":
      location.href = "footage.html";
      break;
    case "home":
    case "all":
      change("all");
      break;
    case "dismiss":
      popup.close();
      break;
    case "focus":
      q.focus();
      q.select();
      break;
    case "clear":
      q.value = "";
      reset();
      refresh();
      q.focus();
      break;
    case "side":
      win.classList.toggle("closed");
      if (!detail) reveal();
      break;
    case "switch":
      $("#compact").click();
      break;
    case "save":
      openBox("search");
      break;
    case "favorite": {
      let v = d.id ? byId(d.id) : w;
      if (v) {
        v.favorite = !v.favorite;
        refresh();
      }
      break;
    }
    case "back":
      if (detail) leave();
      else if (q.value) {
        act("clear");
        q.blur();
      } else if (activeId || temp) change("all");
      else win.classList.add("closed");
      break;
    case "detail":
    case "ng":
      enter();
      break;
    case "channel":
      site = d.site;
      showDetail(w);
      break;
    case "asset":
      asset(k);
      break;
    case "edit":
      if (w) edit(w);
      break;
    case "project":
      dialog(
        "編集データの保管先",
        field(
          "project",
          "Resolve プロジェクトの名前・保管場所",
          w.project,
          "例　作品名.drp またはライブラリ内の場所",
        ) + '<p class="footnote">保管先をメモする見本です。実際のバックアップは作成されません。</p>',
        "反映する",
        (v) => {
          w.project = v.project.trim();
        },
      );
      break;
    case "add":
    case "multi":
    case "version":
      addMovie(a === "version");
      break;
    case "newVersion":
    case "newWork": {
      let v = remaining().find((e) => e.id === Number(d.id));
      if (!v) return;
      if (a === "newVersion")
        dialog(
          "版の名前",
          `<p class="lede">${esc(v.name)}</p>` + field("label", "表示名", "", "例　X 版"),
          "追加する",
          (f) => {
            w.variants.push({ ...v, label: f.label.trim() || "別バージョン" });
          },
        );
      else
        edit(
          {
            ...v,
            title: v.name.replace(/\.[^.]+$/, ""),
            used: [],
            possible: [],
            project: "",
            favorite: false,
            variants: [],
            subs: [],
            label: "完成版",
            note: "",
            dest: "",
            records: {},
            custom: {},
            checked: {},
          },
          true,
        );
      break;
    }
    case "use":
    case "skip":
    case "unuse":
      popup.close();
      w.possible = w.possible.filter((j) => j !== k);
      w.used = w.used.filter((j) => j !== k);
      if (a === "use") w.used.push(k);
      if (a === "unuse") w.possible.push(k);
      refresh();
      break;
    case "addAsset":
      addAsset();
      break;
    case "openRelated":
      popup.close();
      selected = +d.id;
      enter();
      break;
    case "copy":
      copyText(d.part === "id" ? parentIds(w).join("\n") : credit(w, site));
      break;
    case "rebuild":
      delete w.custom[site];
      $("#credit").value = credit(w, site);
      break;
    case "record":
      postLog(w);
      break;
    case "preview":
      if (w) preview(d.vid ? versions(w).find((v) => v.id === +d.vid) : w);
      break;
    case "closepreview":
      modal.close();
      break;
    case "play":
      play();
      break;
  }
}
function select(id) {
  selected = id;
  site = cur().dest.includes("n") ? "n" : cur().dest[0] || "y";
  refresh();
  list.focus({ preventScroll: true });
  reveal();
}
document.addEventListener("click", (e) => {
  if (panel.contains(e.target)) return;
  let b = e.target.closest("button,[data-work]");
  if (!b) return;
  let d = b.dataset;
  if (d.act) act(d.act, d);
  else if (d.mode) {
    mode = d.mode;
    theme();
  } else if (d.kind) change(d.kind);
  else if (d.saved) jump(d.saved);
  else if (d.open) openBox(d.open);
  else if (d.layout) {
    layout = d.layout;
    refresh();
    reveal();
  } else if (d.work) select(+d.work);
});
list.ondblclick = (e) => {
  if (e.target.closest("[data-work]") && !e.target.closest("button")) enter();
};
document.addEventListener("keydown", (e) => {
  if (e.isComposing || e.keyCode === 229 || popup.open) return;
  if (panel.open) {
    if (capturing) record(e);
    return;
  }
  let a = keyAction(e);
  if (modal.open) {
    if (a === "preview" || a === "back") {
      e.preventDefault();
      if (a === "back") modal.close();
      else play();
    }
    return;
  }
  if (e.target.matches("input,textarea,select,[contenteditable=true]")) {
    if (e.key === "Escape" && e.target === q) {
      act("clear");
      q.blur();
    }
    if (e.key === "Enter" && e.target === q) list.focus();
    return;
  }
  if (!a || a === "global" || (a === "ng" && e.target.closest("button,a"))) return;
  e.preventDefault();
  if (["left", "right", "up", "down"].includes(a)) {
    let n = layout === "grid" ? getComputedStyle(list).gridTemplateColumns.split(" ").length : 1,
      i = rows.findIndex((v) => v.id === selected);
    let v = rows[i + { left: -1, right: 1, up: -n, down: n }[a]];
    if (!v) return;
    if (detail) {
      selected = v.id;
      enter();
    } else select(v.id);
  } else if (!e.repeat) act(a);
});
sort.onchange = () => {
  list.scrollTop = 0;
  refresh();
  reveal();
};
q.oninput = () => {
  reset();
  refresh();
};
mq.addEventListener("change", theme);
list.setAttribute("role", "listbox");
theme();
hints();
refresh();
if (location.hash === "#detail") enter();
if (location.hash === "#history") asset("tune");
