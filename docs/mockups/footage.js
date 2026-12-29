const DATA = sample.footage();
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
const panel = document.querySelector("#config");
let mode = ["main", "dawn"].includes(opts.get("theme")) ? opts.get("theme") : "auto";
let layout = "grid",
  kind = "2030-04-16",
  multi = false,
  focusId = 402,
  picked = [402],
  anchor = 402,
  rows = [],
  frame = 4,
  playing = 0,
  toast;
const groups = { lib: "ライブラリ", days: "撮影日　2030年", saved: "保存した検索" };
const dates = [...new Set(items.map((a) => a.d))].sort().reverse(),
  fmtDate = (d) => {
    let t = new Date(d + "T12:00:00");
    return t.getMonth() + 1 + "月" + t.getDate() + "日（" + "日月火水木金土"[t.getDay()] + "）";
  };
const defs = {
  all: ["clip", "すべての撮影映像"],
  fav: ["star", "お気に入り"],
  blank: ["flag", "印なし"],
  ng: ["reject", "NG"],
  ...Object.fromEntries(dates.map((d) => [d, ["calendar", fmtDate(d)]])),
};
const initialSearch = [
  { id: "lake", title: "湖畔の候補", q: "湖畔", flag: "お気に入り", layout: "grid" },
  { id: "short", title: "15秒未満のカット", length: "15秒未満", ngfilter: "NG を隠す", layout: "strip" },
];
const initSide = () => ({
  order: Object.keys(groups),
  off: [],
  lib: ["all", "fav", "blank", "ng"],
  days: dates.slice(),
  hidden: [],
});
const q = $("#q"),
  list = $("#collection"),
  info = $("#info"),
  win = $("#window"),
  modal = $("#preview"),
  sort = $("#sort");
const byId = (id) => items.find((a) => a.id === +id),
  cur = () => byId(focusId),
  batch = (id) => items.filter((a) => a.batch === +id);
const digits = (n) => ("0" + n).slice(-2),
  clock = (n) => Math.floor(Math.round(n) / 60) + ":" + digits(Math.round(n) % 60),
  total = (L) => L.reduce((s, a) => s + a.dur, 0);
const thumb = (a, j) => '<img alt="" draggable="false" src="' + a.frames[j] + '">';
const flagName = (a) => (a.fav ? "お気に入り" : a.ng ? "NG" : "印なし");
const folded = new Set();
function notify(t) {
  clearTimeout(toast);
  $("#notice").textContent = t;
  $("#notice").classList.add("show");
  toast = setTimeout(() => $("#notice").classList.remove("show"), 2200);
}
const clone = (x) => JSON.parse(JSON.stringify(x));
const actions = {
  global: "呼び出し・非表示",
  focus: "撮影映像を検索",
  save: "検索条件を開く",
  preview: "連続プレビュー",
  favorite: "お気に入りを切り替え",
  ng: "NG を切り替え",
  side: "詳細の表示を切り替え",
  edit: "メモを編集",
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
  ng: binding("x", "", "code"),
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
    "非表示にしても、映像や保存した検索は残ります。</p>";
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
      textField("title", "保存名", c.title, "例　湖畔のお気に入り", 32) +
      textField("q", "キーワード", c.q, "撮影内容・メモ・ファイル名など") +
      '<div class="pairs">' +
      pickField(
        "date",
        "撮影日",
        c.date,
        dates.map((d) => [d, defs[d][1]]),
      ) +
      pickField("flag", "印", c.flag, named(["お気に入り", "NG", "印なし"])) +
      pickField("length", "長さ", c.length, named(["15秒未満", "30秒未満", "30秒以上"])) +
      pickField("ngfilter", "NG の扱い", c.ngfilter, named(["NG を隠す"])) +
      "</div>" +
      '<div class="matchline">' +
      ic("search") +
      '<strong id="hits"></strong><span>すべての条件に合う映像を表示</span></div><p class="msg" role="alert"></p></div>' +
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
  $("#hits").textContent = matches(readSearch()).length + " 本が一致";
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
  confirmSetting("検索条件を削除しました。映像は残っています。");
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
  return dates.includes(k) ? { date: k } : k === "all" ? {} : { flag: defs[k][1] };
}
function current() {
  return findSaved(activeId) || temp || criteria(kind);
}
function matches(c, extra = "") {
  const tokens = norm([c.q, extra].join(" ")).split(/\s+/).filter(Boolean);
  return items.filter((a) => {
    if ((c.date && c.date !== a.d) || (c.flag && c.flag !== flagName(a)) || (c.ngfilter && a.ng))
      return false;
    if (
      (c.length === "15秒未満" && a.dur >= 15) ||
      (c.length === "30秒未満" && a.dur >= 30) ||
      (c.length === "30秒以上" && a.dur < 30)
    )
      return false;
    const words = norm(
      [a.name, a.d, fmtDate(a.d), a.t, a.note, a.title, a.memo, a.model, flagName(a)].join(" "),
    );
    return tokens.every((t) => words.includes(t));
  });
}
function members(k) {
  return matches(criteria(k));
}
function reset() {
  stop();
  folded.clear();
  picked = [];
  focusId = 0;
  anchor = 0;
  multi = false;
  list.scrollTop = 0;
}
function change(k) {
  reset();
  temp = null;
  activeId = "";
  kind = k;
  q.value = "";
  refresh();
}
function jump(id) {
  let c = findSaved(id);
  if (!c) return;
  reset();
  kind = "all";
  temp = null;
  activeId = id;
  q.value = "";
  layout = c.layout || "grid";
  sort.selectedIndex = c.sort || 0;
  refresh();
}
function grouping() {
  const order = sort.selectedIndex ? 1 : -1,
    results = matches(current(), q.value).sort((a, b) => order * (a.d + a.t).localeCompare(b.d + b.t));
  let chunks = new Map();
  results.forEach((a) => {
    if (!chunks.has(a.batch)) chunks.set(a.batch, []);
    chunks.get(a.batch).push(a);
  });
  return { chunks, results };
}
function takeHtml(a) {
  let i = a.id,
    strip = layout === "strip",
    sel = picked.includes(i),
    foc = focusId === i;
  let flag = a.fav
    ? '<button tabindex="-1" class="badge star" data-mark="fav" title="お気に入りから外す">' +
      ic("star") +
      "</button>"
    : a.ng
      ? '<button tabindex="-1" data-mark="ng" class="badge ng" title="NG を解除">NG</button>'
      : '<button tabindex="-1" class="badge newstar" data-mark="fav" title="お気に入りに追加">' +
        ic("star") +
        "</button>";
  let tick = multi ? '<span class="checkmark">' + (sel ? ic("check") : "") + "</span>" : "";
  let images = strip ? [0, 2, 4, 6, 8].map((j) => thumb(a, j)).join("") : thumb(a, a.cover);
  return (
    '<div role="option" aria-selected="' +
    sel +
    '" tabindex="-1" draggable="true" data-id="' +
    i +
    '" aria-label="' +
    a.name +
    " " +
    a.t +
    " " +
    clock(a.dur) +
    " " +
    flagName(a) +
    '" class="take ' +
    (foc ? "focus " : "") +
    (sel ? "selected" : "") +
    '"><div class="scene">' +
    images +
    flag +
    tick +
    '<div class="cursor"></div><span class="origin"></span>' +
    (!strip ? '<span class="timecode">' + clock(a.dur) + "</span>" : "") +
    '</div><div class="tmeta">' +
    a.name +
    (strip ? "<span>" + clock(a.dur) + "</span>" : "") +
    "<time>" +
    a.t +
    "</time></div></div>"
  );
}
function groupHtml(id, l) {
  let a = l[0],
    all = batch(id),
    start = all[0].t.slice(0, 5),
    end = all.at(-1).t.slice(0, 5),
    time =
      (current().date ? "" : a.d.slice(5).replace("-", "/") + "　") +
      start +
      (start === end ? "" : " – " + end);
  let filled = l.every((a) => picked.includes(a.id));
  return (
    '<div class="roll ' +
    (folded.has(id) ? "fold" : "") +
    '" data-batch="' +
    id +
    '"><div class="rollhead"><button class="stamp" data-bact="fold" aria-expanded="' +
    !folded.has(id) +
    '">' +
    ic("chev") +
    "<b>" +
    esc(a.title) +
    '</b></button><button class="smallEdit" data-bact="edit" title="この時間帯の名前・共通メモを編集">' +
    ic("edit") +
    '</button><span class="range">' +
    time +
    "<i></i>" +
    l.length +
    ' 本</span><button class="selall" data-bact="select">' +
    (filled && multi ? "選択を解除" : "まとめて選択") +
    '</button></div><div class="contact">' +
    l.map(takeHtml).join("") +
    "</div></div>"
  );
}
function refresh() {
  let { chunks, results } = grouping();
  rows = results.filter((a) => !folded.has(a.batch));
  picked = picked.filter((id) => results.some((a) => a.id === id));
  if (!results.some((a) => a.id === focusId)) {
    focusId = picked.at(-1) || rows[0]?.id || 0;
    anchor = focusId;
    frame = cur()?.cover || 0;
    if (!multi && focusId) picked = [focusId];
    stop();
  }
  choices();
  $("#cat").textContent = activeId ? current().title : temp ? "検索結果" : defs[kind][1];
  $("#amt").textContent = results.length + " 本";
  $("#order").textContent = sort.selectedOptions[0].textContent;
  q.placeholder = dates.includes(kind)
    ? "この日の映像を検索"
    : kind === "all" && !activeId && !temp
      ? "撮影映像を検索"
      : "表示中の映像を検索";
  $("#hint").hidden = !!q.value;
  $("[data-act=clear]").hidden = !q.value;
  $("#query").classList.toggle("applied", !!(activeId || temp));
  $("#multi").classList.toggle("active", multi);
  $("#multi").innerHTML = ic("sel") + (multi ? "選択を終了" : "複数選択");
  $("#multi").setAttribute("aria-pressed", String(multi));
  document.querySelectorAll("[data-layout]").forEach((b) => {
    b.classList.toggle("sel", layout === b.dataset.layout);
    b.setAttribute("aria-pressed", String(b.classList.contains("sel")));
  });
  let f = $("#summaryFilters"),
    c = current();
  f.hidden = !(activeId || temp);
  if (!f.hidden)
    f.innerHTML =
      "<div><span>" +
      esc([c.q, c.date, c.flag, c.length, c.ngfilter].filter(Boolean).join("　") || "条件なし") +
      '</span></div><button data-open="search">' +
      ic("edit") +
      '条件を編集</button><button title="絞り込みを解除" data-act="all">' +
      ic("x") +
      "</button>";
  list.className = (layout === "strip" ? "strip" : "tiles") + (multi ? " picking" : "");
  list.innerHTML = results.length
    ? [...chunks].map(([id, l]) => groupHtml(id, l)).join("")
    : '<div class="blankview">' +
      ic("search") +
      '<p>条件に合う映像がありません</p><button class="plain" data-act="all">すべての映像を見る</button></div>';
  $("#summary").textContent =
    picked.length + " 本を選択" + (multi ? "　計 " + clock(total(picked.map(byId))) : "");
  drawInfo();
}
function rail(a) {
  return (
    '<div class="rail" role="slider" tabindex="0" aria-label="場面を選択" aria-valuemin="1" aria-valuemax="9" aria-valuenow="' +
    (frame + 1) +
    '" style="--point:' +
    ((frame + 0.5) / 9) * 100 +
    '%">' +
    a.frames.map((_, j) => thumb(a, j)).join("") +
    '</div><div class="transport"><button data-act="preview" title="9場面を順番に表示">' +
    ic(playing ? "pause" : "play") +
    "</button><strong>" +
    clock((a.dur * (frame + 0.5)) / 9) +
    "</strong><span>/</span>" +
    clock(a.dur) +
    "<small>9 場面のプレビュー</small></div>"
  );
}
function drawInfo() {
  let a = cur();
  if (!a) {
    info.innerHTML =
      '<div class="blankview">' + ic("film") + "<p>映像を選択すると詳細が表示されます</p></div>";
    return;
  }
  let player =
    '<div class="movie" data-act="preview">' +
    thumb(a, frame) +
    '<button data-act="expand" title="プレビューを拡大">' +
    ic("expand") +
    "</button></div>" +
    rail(a);
  let hl = multi ? "選択した映像" : "映像の詳細";
  let head =
    '<div class="detailTitle"><h2>' +
    hl +
    "</h2>" +
    (multi
      ? '<span class="summed">' + picked.length + " 本　計 " + clock(total(picked.map(byId))) + "</span>"
      : '<button class="plain" data-act="edit">' + ic("edit") + "編集</button>") +
    "</div>";
  let name =
    '<div class="rname"><h2>' +
    a.name +
    '</h2></div><div class="faint">' +
    a.d.replaceAll("-", "/") +
    "　" +
    a.t +
    "<i></i>" +
    clock(a.dur) +
    "</div>";
  let marks =
    '<div class="marks"><button class="plain ' +
    (a.fav ? "liked" : "") +
    '" data-mark="fav" aria-pressed="' +
    a.fav +
    '">' +
    ic("star") +
    'お気に入り</button><button class="plain ' +
    (a.ng ? "bad" : "") +
    '" data-mark="ng" aria-pressed="' +
    a.ng +
    '">' +
    ic("reject") +
    "NG</button></div>";
  let detail =
    '<div class="block"><div class="editline"><h3>この映像のメモ</h3><button title="メモを編集" data-act="edit">' +
    ic("edit") +
    '</button></div><p class="noteText" data-act="edit">' +
    esc(a.note || "メモを追加…") +
    '</p></div><div class="block"><div class="editline"><h3>共通メモ</h3><button title="時間帯の名前・共通メモを編集" data-act="group">' +
    ic("edit") +
    '</button></div><div class="rolltitle">' +
    ic("folder") +
    esc(a.title) +
    '</div><p class="noteText" data-act="group">' +
    esc(a.memo || "まとめてメモを追加…") +
    '</p></div><div class="block"><div class="metaLink"><b>使用作品</b><span>未登録</span></div></div>';
  let selected =
    '<div class="block films"><div class="selectmeta"><h3>選択中の ' +
    picked.length +
    ' 本</h3><button data-act="deselect">選択を解除</button></div>' +
    picked
      .map(byId)
      .map(
        (b) =>
          '<div class="trayrow ' +
          (a === b ? "cur" : "") +
          '" data-show="' +
          b.id +
          '">' +
          thumb(b, b.cover) +
          "<span>" +
          b.name +
          "<small>" +
          b.t +
          "</small></span><b>" +
          clock(b.dur) +
          '</b><button data-remove="' +
          b.id +
          '" title="選択から外す">' +
          ic("x") +
          "</button></div>",
      )
      .join("") +
    (!picked.length ? '<p class="noteText">一覧から使いたい映像を選択</p>' : "") +
    "</div>";
  let drag =
    '<div class="carry"><button class="primary" draggable="true" data-act="handoff">' +
    ic("grip") +
    picked.length +
    " 本を Resolve にドラッグ</button><small>操作見本のため、実際のファイルは渡しません</small></div>";
  info.innerHTML =
    head +
    '<div class="scroll">' +
    player +
    name +
    (multi
      ? selected
      : '<div class="faint" style="margin-top:5px">' +
        a.model +
        "<i></i>" +
        a.dim +
        "<i></i>" +
        a.fps +
        " fps</div>" +
        marks +
        detail) +
    "</div>" +
    (multi && picked.length ? drag : "");
}
function scrub(j) {
  let a = cur();
  if (!a) return;
  frame = Math.max(0, Math.min(8, j));
  document.querySelectorAll(".movie>img,.bigStill>img").forEach((img) => (img.src = a.frames[frame]));
  document.querySelectorAll(".rail").forEach((el) => {
    el.style.setProperty("--point", ((frame + 0.5) / 9) * 100 + "%");
    el.setAttribute("aria-valuenow", frame + 1);
  });
  document
    .querySelectorAll(".transport strong")
    .forEach((el) => (el.textContent = clock((a.dur * (frame + 0.5)) / 9)));
}
function controls() {
  document
    .querySelectorAll(".transport button")
    .forEach((el) => (el.innerHTML = ic(playing ? "pause" : "play")));
}
function stop() {
  if (playing) {
    clearInterval(playing);
    playing = 0;
    controls();
  }
}
function play() {
  if (!cur()) return;
  if (playing) return stop();
  scrub(0);
  playing = setInterval(() => {
    if (frame === 8) stop();
    else scrub(frame + 1);
  }, 420);
  controls();
}
function expand() {
  if (!cur()) return;
  modal.innerHTML =
    '<div class="detailTitle"><h2>' +
    cur().name +
    '</h2><button aria-label="閉じる" data-act="collapse">' +
    ic("x") +
    '</button></div><div class="bigStill" data-act="preview">' +
    thumb(cur(), frame) +
    "</div>" +
    rail(cur());
  modal.showModal();
}
modal.onclose = () => {
  stop();
  modal.innerHTML = "";
};
function showMemo(id, shared) {
  let a = byId(id),
    n = batch(a.batch).length;
  panel.className = "memoEdit";
  tab = "memo";
  capturing = "";
  showConfig(
    topbar(shared ? "撮影グループを編集" : a.name + " のメモ") +
      '<form id="memobox"><div class="inside">' +
      (shared ? textField("group", "グループ名", a.title, "撮影内容", 35) : "") +
      "<label>" +
      (shared ? "共通メモ" : "この映像のメモ") +
      '<textarea maxlength="240" name="memo" placeholder="気づいたことをひとこと">' +
      esc(shared ? a.memo : a.note) +
      '</textarea></label><p class="help">' +
      ic("info") +
      (shared ? "同じ時間帯の " + n + " 本に反映します。" : "この映像だけに反映します。") +
      '元ファイルは変更しません。</p></div><div class="cfoot">' +
      cmd("cancel", "キャンセル") +
      '<button class="primary">反映する</button></div></form>',
  );
  let form = $("#memobox");
  form.onsubmit = (e) => {
    e.preventDefault();
    let memo = form.elements.memo.value.trim();
    if (shared) {
      let title = form.elements.group.value.trim() || "名前なし";
      batch(a.batch).forEach((b) => {
        b.title = title;
        b.memo = memo;
      });
    } else a.note = memo;
    panel.close();
    refresh();
    notify("見本に反映しました");
  };
  form.elements.memo.focus();
}
function mark(id, k) {
  let a = byId(id);
  if (!a) return;
  a[k] = !a[k];
  if (a[k]) a[k === "fav" ? "ng" : "fav"] = false;
  refresh();
}
function focusTake(id, at) {
  stop();
  focusId = id;
  frame = at ?? cur()?.cover ?? 0;
}
function reveal() {
  $(".take.focus")?.scrollIntoView({ block: "nearest", inline: "nearest" });
}
function select(id, add = false, range = false, key = false, at) {
  if (!byId(id)) return;
  let i = rows.findIndex((a) => a.id === anchor),
    j = rows.findIndex((a) => a.id === id);
  if (range && i >= 0 && j >= 0) {
    multi = true;
    picked = rows.slice(Math.min(i, j), Math.max(i, j) + 1).map((a) => a.id);
  } else if ((multi || add) && !key) {
    multi = true;
    anchor = id;
    picked = picked.includes(id) ? picked.filter((x) => x !== id) : picked.concat(id);
  } else if (!multi) {
    anchor = id;
    picked = [id];
  } else anchor = id;
  focusTake(id, at);
  refresh();
  if (key) reveal();
}
function resetMulti() {
  multi = false;
  picked = cur() ? [focusId] : [];
  anchor = focusId;
  refresh();
}
function action(k) {
  let a = cur();
  switch (k) {
    case "home":
      location.href = "materials.html";
      break;
    case "all":
      change("all");
      break;
    case "later":
      location.href = "works.html";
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
      reveal();
      break;
    case "switch":
      $("#compact").click();
      break;
    case "save":
      openBox("search");
      break;
    case "group":
    case "edit":
      if (a) showMemo(a.id, k === "group");
      break;
    case "multi":
      if (multi) resetMulti();
      else {
        multi = true;
        refresh();
      }
      break;
    case "deselect":
      picked = [];
      refresh();
      break;
    case "favorite":
      mark(focusId, "fav");
      break;
    case "ng":
      mark(focusId, "ng");
      break;
    case "preview":
      if (win.classList.contains("closed") && !modal.open) expand();
      play();
      break;
    case "expand":
      expand();
      break;
    case "collapse":
      modal.close();
      break;
    case "handoff":
      notify("選択した元動画をまとめて渡す想定です。見本では転送しません。");
      break;
    case "back":
      if (playing) stop();
      else if (multi) resetMulti();
      else if (q.value) {
        q.value = "";
        reset();
        refresh();
      } else if (temp || activeId) change("all");
      else win.classList.add("closed");
      break;
  }
}
function ratio(e, el) {
  let r = el.getBoundingClientRect();
  return Math.min(0.999, Math.max(0, (e.clientX - r.left) / r.width));
}
list.addEventListener("pointermove", (e) => {
  let el = e.target.closest(".scene");
  if (!el || e.pointerType === "touch" || e.target.closest("button") || e.buttons) return;
  let a = byId(el.parentElement.dataset.id),
    pos = ratio(e, el),
    j = Math.floor(pos * 9);
  el.style.setProperty("--point", pos * 100 + "%");
  el.classList.add("scrubbing");
  if (layout === "grid" && el.dataset.j !== String(j)) el.firstElementChild.src = a.frames[j];
  el.dataset.j = j;
  el.querySelector(".origin").textContent = clock((a.dur * (j + 0.5)) / 9);
  if (a === cur() && !playing) scrub(j);
});
list.addEventListener("pointerout", (e) => {
  let el = e.target.closest(".scene");
  if (!el || el.contains(e.relatedTarget)) return;
  let a = byId(el.parentElement.dataset.id);
  el.classList.remove("scrubbing");
  el.querySelector(".origin").textContent = "";
  delete el.dataset.j;
  if (layout === "grid") el.firstElementChild.src = a.frames[a.cover];
});
document.addEventListener("pointerdown", (e) => {
  let el = e.target.closest(".rail");
  if (!el) return;
  el.setPointerCapture(e.pointerId);
  stop();
  scrub(Math.floor(ratio(e, el) * 9));
});
document.addEventListener("pointermove", (e) => {
  let el = e.target.closest(".rail");
  if (el && el.hasPointerCapture(e.pointerId)) scrub(Math.floor(ratio(e, el) * 9));
});
document.addEventListener("dragstart", (e) => {
  if (e.target.closest(".take,.carry")) {
    e.preventDefault();
    action("handoff");
  }
});
document.addEventListener("click", (e) => {
  if (panel.contains(e.target)) return;
  let b = e.target.closest("button,[data-act],[data-show],.take");
  if (!b) return;
  let d = b.dataset;
  if (d.mode) {
    mode = d.mode;
    theme();
  } else if (d.kind) change(d.kind);
  else if (d.saved) jump(d.saved);
  else if (d.open) {
    stop();
    openBox(d.open);
  } else if (d.act) action(d.act);
  else if (d.layout) {
    layout = d.layout;
    refresh();
    reveal();
    list.focus({ preventScroll: true });
  } else if (d.mark) {
    mark(b.closest(".take")?.dataset.id || focusId, d.mark);
  } else if (d.bact) {
    let id = +b.closest(".roll").dataset.batch,
      L = grouping().chunks.get(id);
    if (d.bact === "fold") {
      if (folded.has(id)) folded.delete(id);
      else folded.add(id);
      refresh();
    } else if (d.bact === "edit") showMemo(L[0].id, true);
    else {
      let ids = L.map((a) => a.id),
        all = multi && ids.every((i) => picked.includes(i));
      picked = all
        ? picked.filter((i) => !ids.includes(i))
        : [...new Set([...(multi ? picked : []), ...ids])];
      multi = true;
      focusTake(all ? picked[0] || L[0].id : L[0].id);
      anchor = focusId;
      refresh();
    }
  } else if (d.remove) {
    picked = picked.filter((i) => i !== +d.remove);
    if (+d.remove === focusId && picked.length) focusTake(picked.at(-1));
    refresh();
  } else if (d.show) {
    focusTake(+d.show);
    refresh();
    reveal();
  } else if (d.id) {
    let sc = e.target.closest(".scene"),
      at = sc && e.detail > 0 ? Math.floor(ratio(e, sc) * 9) : undefined;
    select(+d.id, e.metaKey || e.ctrlKey, e.shiftKey, false, at);
    list.focus({ preventScroll: true });
  }
});
document.addEventListener("keydown", (e) => {
  if (e.isComposing || e.keyCode === 229) return;
  if (panel.open) {
    if (capturing) record(e);
    return;
  }
  let k = keyAction(e);
  if (e.target.matches("input,select,textarea,[contenteditable=true]")) {
    if (e.key === "Escape" && e.target === q) {
      action("clear");
      q.blur();
    }
    if (e.key === "Enter" && e.target === q) list.focus();
    return;
  }
  if (e.target.matches(".rail") && ["ArrowLeft", "ArrowRight"].includes(e.key)) {
    e.preventDefault();
    stop();
    scrub(frame + (e.key === "ArrowLeft" ? -1 : 1));
    return;
  }
  if (modal.open) {
    if (k === "preview" || k === "back") {
      e.preventDefault();
      if (k === "preview") play();
      else modal.close();
    }
    return;
  }
  if (!k && e.shiftKey) {
    let a = keyAction(e, true);
    if (["up", "down", "left", "right"].includes(a)) k = a;
  }
  if (!k || k === "global") {
    if (e.key === "Enter" && multi && cur() && !e.target.closest("button,a")) {
      e.preventDefault();
      select(focusId, true);
    }
    return;
  }
  e.preventDefault();
  if (["left", "right", "up", "down"].includes(k)) {
    let i = rows.findIndex((a) => a.id === focusId),
      j = i;
    if (k === "left" || k === "right") j += k === "left" ? -1 : 1;
    else {
      let els = [...document.querySelectorAll(".roll:not(.fold) .take")],
        from = els[i];
      if (!from && rows[0]) return select(rows[0].id, false, false, true);
      let dir = k === "up" ? -1 : 1,
        visible = els.filter((v) => (v.offsetTop - from.offsetTop) * dir > 0);
      visible.sort(
        (x, y) =>
          Math.abs(x.offsetTop - from.offsetTop) - Math.abs(y.offsetTop - from.offsetTop) ||
          Math.abs(x.offsetLeft - from.offsetLeft) - Math.abs(y.offsetLeft - from.offsetLeft),
      );
      if (visible[0]) j = els.indexOf(visible[0]);
    }
    if (rows[j]) select(rows[j].id, false, e.shiftKey, true);
  } else if (!e.repeat) action(k);
});
sort.onchange = () => {
  list.scrollTop = 0;
  reset();
  refresh();
};
q.oninput = () => {
  reset();
  refresh();
};
mq.addEventListener("change", theme);
document.addEventListener("visibilitychange", () => {
  if (document.hidden) stop();
});
$(".legends").insertAdjacentHTML(
  "afterbegin",
  '<span class="explainer">' + ic("scrub") + "左右になぞって確認</span>",
);
list.setAttribute("role", "listbox");
list.setAttribute("aria-multiselectable", "true");
if (location.hash === "#compare" || opts.get("view") === "compare") {
  kind = "2030-04-02";
  layout = "strip";
  sort.selectedIndex = 1;
  multi = true;
  mode = "dawn";
  picked = [101, 102, 105];
  focusId = anchor = 105;
  frame = 3;
}
theme();
hints();
refresh();
