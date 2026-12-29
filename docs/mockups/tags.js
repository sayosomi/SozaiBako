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
const kinds = ["画像", "音声", "動画"],
  kindIcon = ["photo", "wave", "clip"];
const shops = [
  ["灯台舎", "https://example.com/todai/sea-collection", "海辺の風景セット"],
  ["風待ち工房", "https://example.com/kaze/summer", "夏の素材集"],
  ["さざなみ文庫", "https://example.com/nami/vol-3", "旅の記録 Vol.3"],
];
const sample = [
  [
    ["潮風の朝", "海 候補 帆船", 0],
    ["薄暮の灯台", "海 候補 灯台", 1],
    ["岬の灯台", "海 候補 灯台", 2],
    ["月夜の海", "海 夜 静か", 3],
    ["夕映えの港", "夕暮れ 旅行 背景", 4],
    ["夜明け前", "夜 灯台 背景", 5],
    ["夏の水平線", "夏 帆船 爽やか", 6],
    ["沖へ向かう船", "海 帆船 背景", 9],
    ["茜色の空", "夕暮れ 空 旅行", 11],
    ["白い帆", "夏 背景 爽やか", 8],
    ["風待ちの午後", "旅行 夏 空", 13],
    ["冬の小島", "海 冬 背景", 17],
  ],
  [
    ["ポンッ", "SE 決定音", 0.28],
    ["カチッ", "SE クリック", 0.11],
    ["ピロン", "SE 決定音", 0.46],
    ["朝の散歩道", "BGM 日常 軽快", 105],
    ["ページをめくる", "SE 紙", 0.76],
    ["風と波の音", "環境音 海 静か", 12],
    ["おどけた足取り", "BGM コミカル 日常", 83],
    ["コトン", "SE かわいい", 0.23],
    ["ドン！", "SE 衝撃 コミカル", 0.38],
    ["夏の改札口", "BGM 爽やか 旅行", 121],
    ["きらり", "SE かわいい 決定音", 0.65],
    ["海岸通り", "BGM 日常 かわいい", 95],
  ],
  [
    ["灯台の明かり", "海 灯台", 1],
    ["水平線の雲", "海 空", 6],
    ["夕暮れの波", "海 灯台", 4],
    ["船出", "海 旅行", 0],
    ["青い入り江", "夏 海 背景", 2],
    ["凪いだ夜", "夜 静か", 5],
    ["薄暮の港", "夕暮れ 背景", 8],
    ["船のある風景", "背景 旅行", 9],
    ["夕焼けの空", "空 夕暮れ", 11],
  ],
];
function dateOf(offset = 0) {
  const d = new Date();
  d.setDate(d.getDate() + offset);
  return [
    d.getFullYear(),
    String(d.getMonth() + 1).padStart(2, "0"),
    String(d.getDate()).padStart(2, "0"),
  ].join("-");
}
const files = sample.map((group, k) =>
  group.map(([title, tags, n], id) => {
    const source = shops[(id + 2) % 3],
      known = id === 2 || id >= 5;
    return {
      id,
      k,
      title,
      tags: tags.split(" "),
      file:
        ["sea_art", "sound", "ocean"][k] +
        "_" +
        String(id + 1).padStart(2, "0") +
        [".png", ".wav", ".mov"][k],
      art: n,
      seconds: k === 1 ? n : [6, 22, 8, 12, 20, 5, 8, 18, 2][id],
      fav: [1, 4, 7].includes(id),
      author: known ? source[0] : "",
      url: known ? source[1] : "",
      date: known ? dateOf(-2) : "",
      note: id === 1 ? "次の動画の冒頭に使う。" : "",
    };
  }),
);
const start = location.hash;
let kind = start.includes("audio") ? 1 : start.includes("video") ? 2 : 0;
let mini = start.includes("mini") || innerWidth < 600,
  light = start.includes("light"),
  mode = start.includes("info") ? "info" : start.includes("list") ? "" : "tags";
let chosen = new Set(start.includes("single") ? [1] : [0, 1, 2]),
  cursor = start.includes("single") ? 1 : 2,
  anchor = start.includes("single") ? 1 : 0,
  filter = "all",
  visible = [];
let recent = ["夏", "旅行", "爽やか", "夕暮れ", "コミカル", "かわいい", "軽快", "静か", "BGM", "SE"];
let previous = [["夏", "コミカル", "旅行"][kind]],
  undoStack = [],
  updates = new Map(),
  keyIndex = -1,
  draft = {},
  toastTimer,
  composing = false;
const current = () => visible.filter((a) => chosen.has(a.id));
const compact = () => app.clientWidth <= 805;
const targets = () => current().length + " 件";
const frequencies = (list) => {
  const m = new Map();
  list.forEach((a) => a.tags.forEach((t) => m.set(t, (m.get(t) || 0) + 1)));
  return [...m.entries()].sort((a, b) => b[1] - a[1]);
};
const allTags = () => unique([...files.flat(1).flatMap((a) => a.tags), ...recent, ...updates.keys()]);
function editedTags(a) {
  let out = a.tags.filter((t) => updates.get(t) !== "remove");
  for (const [tag, op] of updates) if (op === "add" && !out.includes(tag)) out.push(tag);
  return out;
}
function announce(message) {
  clearTimeout(toastTimer);
  $("#toast").textContent = message;
  $("#toast").hidden = false;
  toastTimer = setTimeout(() => ($("#toast").hidden = true), 2600);
}
function focusGrid() {
  $("#results").focus({ preventScroll: true });
}
function duration(t) {
  return t < 1 ? t + "秒" : Math.floor(t / 60) + ":" + String(t % 60).padStart(2, "0");
}
function poster(a, place = "") {
  return `<div class="poster">${art(a.art, 0, place)}${kind === 2 ? "<time>" + duration(a.seconds) + "</time>" : ""}${a.fav ? '<span class="fav marked">' + icon("star") + "</span>" : ""}</div>`;
}

const menus = [
  ["all", "stack", "すべての素材"],
  ["fav", "star", "お気に入り"],
  ["missing", "url", "配布元未登録"],
  ["untagged", "tag", "タグなし"],
];
function matches(a, id) {
  if (id === "all") return true;
  if (id === "fav") return a.fav;
  if (id === "missing") return !a.url;
  if (id === "untagged") return a.tags.length === 0;
  return a.tags.includes(id.slice(4));
}
function filterList() {
  let words = norm($("#term").value).split(/\s+/);
  visible = files[kind].filter(
    (a) =>
      matches(a, filter) &&
      words.every((w) => norm([a.file, a.title, a.note, a.author, a.url, ...a.tags].join(" ")).includes(w)),
  );
  const ids = visible.map((a) => a.id);
  chosen = new Set(ids.filter((id) => chosen.has(id)));
  if (!chosen.size && ids.length) chosen.add(ids[0]);
  if (!chosen.has(cursor)) cursor = [...chosen][0] ?? -1;
  if (!ids.includes(anchor)) anchor = cursor;
  if (!chosen.size) mode = "";
}
function sidebar() {
  const row = ([id, ic, label, n]) =>
    `<button data-filter="${esc(id)}" class="${id === "fav" ? "star " : ""}${filter === id ? "active" : ""}">${icon(ic)}<span>${esc(label)}</span><small>${n ?? files[kind].filter((a) => matches(a, id)).length}</small></button>`;
  const freq = frequencies(files[kind]);
  $("#side").innerHTML =
    "<h3>ライブラリ</h3>" +
    menus.map(row).join("") +
    "<h3>タグ</h3>" +
    freq.map(([t, n]) => row(["tag:" + t, "tag", t, n])).join("");
  $("#heading").textContent =
    filter === "all" ? kinds[kind] : (menus.find((m) => m[0] === filter)?.[2] ?? filter.slice(4));
  $("#count").textContent = visible.length + " 件";
}
function theme() {
  document.documentElement.dataset.theme = light ? "dawn" : "main";
  app.classList.toggle("mini", mini);
  $("#theme").innerHTML = icon(light ? "moon" : "sun");
  $("#mini").innerHTML = icon(mini ? "expand" : "min");
}
function listing() {
  $("#tabs").innerHTML = kinds
    .map(
      (s, k) =>
        `<button data-kind="${k}" class="${k === kind ? "on" : ""}">${icon(kindIcon[k])}${s}</button>`,
    )
    .join("");
  sidebar();
  $("#results").innerHTML = visible.length
    ? `<div class="${kind === 1 ? "audios" : "tiles"}">${visible
        .map((a) => {
          const check = `<span class="tick" data-check="${a.id}" title="選択に追加・解除">${icon("check")}</span>`;
          if (kind === 1)
            return `<button class="sound" data-id="${a.id}">${check}<div class="item"><div><b>${a.title}</b><div class="tagline"></div></div></div>${wave(a.id, a.seconds > 15)}<time>${duration(a.seconds)}</time></button>`;
          return `<button class="media" data-id="${a.id}">${poster(a)}${check}<div class="caption"><div class="meta"><b>${esc(a.title)}</b><small>${a.file.split(".")[1].toUpperCase()}</small></div><div class="tagline"></div></div></button>`;
        })
        .join("")}</div>`
    : '<div class="empty">当てはまる素材はありません<button id="all">すべて表示</button></div>';
  refreshGrid();
}
function refreshGrid() {
  $("#selected").textContent = chosen.size ? targets() + "を選択中" : "";
  $("#every").disabled = !visible.length;
  $("#every").textContent = chosen.size === visible.length && visible.length > 1 ? "1件に戻す" : "すべて選択";
  $("#undo").disabled = !undoStack.length;
  for (const id of ["tags", "info"]) {
    $("#" + id).classList.toggle("on", mode === id);
    $("#" + id).disabled = !chosen.size;
  }
  for (const tile of all("[data-id]")) {
    const a = files[kind][+tile.dataset.id],
      active = chosen.has(a.id);
    tile.classList.toggle("picked", active);
    tile.setAttribute("aria-pressed", String(active));
    const preview = mode === "tags" && active ? editedTags(a) : a.tags;
    const tags = unique([...a.tags, ...preview]);
    const chips = tags.map((t) => {
      const added = !a.tags.includes(t),
        removed = !preview.includes(t);
      return `<span class="${added ? "added" : removed ? "removed" : ""}">${added ? "＋" : ""}${esc(t)}</span>`;
    });
    const line = tile.querySelector(".tagline");
    line.innerHTML = tags.length ? chips.join("") : "<em>タグなし</em>";
    line.title = preview.join("、");
    tile.title = a.file + "　" + preview.join("、");
  }
  const next = $("#repeat");
  next.disabled = !chosen.size || !previous.length;
  next.title = previous.length
    ? "直前に追加したタグだけを適用　" + previous.join("、")
    : "直前の追加はありません";
  next.innerHTML =
    icon("repeat") +
    `<span>直前のタグを追加</span><b>${esc(shorten(previous.join("・") || "なし", 14))}</b>${cap("⇧ T")}`;
}
function heading() {
  $("#editorTitle").innerHTML =
    mode === "tags" ? icon("tag") + "タグを編集" : icon("edit") + "素材情報を編集";
  $("#qty").textContent = targets();
  const names = current().map((a) => a.title);
  $("#pickedNames").textContent =
    names.slice(0, 3).join("、") + (names.length > 3 ? "　ほか " + (names.length - 3) + " 件" : "");
  $("#pickedNames").title = names.join("、");
  $("#panel").hidden = !mode;
  $("#tagForm").hidden = mode !== "tags";
  $("#infoForm").hidden = mode !== "info";
  $("#fields").scrollTop = 0;
}
function tagButton(t, label = "", isNew = false) {
  const added = updates.get(t) === "add";
  return `<button class="suggest${added ? " chosen" : ""}" data-tag="${esc(t)}" data-op="add" aria-pressed="${added}">${icon(added ? "check" : "plus")}<span>${esc(label || t)}</span>${isNew ? "<small>新規作成</small>" : ""}</button>`;
}
function suggestions() {
  const q = $("#find").value.trim();
  $("#clear").hidden = !q;
  const used = frequencies(current());
  const shared = new Set(used.filter(([, n]) => n === chosen.size).map(([t]) => t));
  const partial = new Set(used.filter(([, n]) => n !== chosen.size).map(([t]) => t));
  const freq = frequencies(files[kind]).map(([t]) => t);
  const available = unique([...freq, ...recent, ...allTags()]).filter((t) => !shared.has(t));
  const group = (title, ic, values) =>
    values.length
      ? `<div class="group"><h2>${icon(ic)}${title}</h2><div class="chips">${values.map((t) => tagButton(t)).join("")}</div></div>`
      : "";
  let html = "";
  if (q) {
    const match = available
      .filter((t) => norm(t).includes(norm(q)))
      .sort((a, b) => (norm(b) === norm(q)) - (norm(a) === norm(q)));
    const exists = [...shared].find((t) => norm(t) === norm(q));
    const canCreate = !exists && !match.some((t) => norm(t) === norm(q)) && !/[、,，]/.test(q);
    html = `<div class="group"><h2>${icon("search")}検索結果</h2><div class="chips">${match.map((t) => tagButton(t)).join("")}${canCreate ? tagButton(q, `「${q}」`, true) : ""}</div>`;
    if (exists) html += "<p>選択中の素材すべてに付いています。</p>";
    else if (!match.length && !canCreate) html += "<p>新しいタグは1つずつ入力してください。</p>";
    html += "</div>";
  } else {
    const priority = unique([...previous, ...recent]);
    const last = priority
      .filter((t) => available.includes(t) && !partial.has(t) && freq.includes(t))
      .slice(0, 4);
    const frequent = freq
      .filter((t) => available.includes(t) && !partial.has(t) && !last.includes(t))
      .slice(0, 8);
    html =
      group("最近使ったタグ", "time", last) + group(kinds[kind] + "でよく使うタグ", kindIcon[kind], frequent);
    if (!html) html = "<p>上の欄からタグを作成できます。</p>";
  }
  $("#candidates").innerHTML = html;
  indicate();
}
function indicate() {
  const options = all("#candidates .suggest");
  if (keyIndex >= options.length) keyIndex = options.length - 1;
  options.forEach((b, i) => b.classList.toggle("keyChoice", i === keyIndex));
  if (options[keyIndex]) options[keyIndex].scrollIntoView({ block: "nearest" });
}
function existing() {
  const list = frequencies(current()),
    n = chosen.size;
  const common = list.filter(([, count]) => count === n),
    mixed = list.filter(([, count]) => count !== n);
  let html = `<div class="group"><h2>${icon("check")}${n === 1 ? "現在のタグ" : "すべてに付いているタグ"}</h2><div class="chips">${common.map(([t]) => `<button class="assigned${updates.get(t) === "remove" ? " strike" : ""}" data-tag="${esc(t)}" data-op="remove" title="${esc(t)} を外す・取り消す"><span>${esc(t)}</span>${icon(updates.has(t) ? "undo" : "x")}</button>`).join("") || '<span class="muted">なし</span>'}</div></div>`;
  if (mixed.length)
    html += `<div class="group"><h2>${icon("stack")}一部に付いているタグ</h2>${mixed.map(([t, count]) => `<div class="mixed"><b>${esc(t)}</b><small>${count} / ${n} 件</small><button class="unify ${updates.get(t) === "add" ? "chosen" : ""}" data-tag="${esc(t)}" data-op="add">${icon(updates.get(t) === "add" ? "check" : "plus")}全件に付ける</button><button class="drop ${updates.get(t) === "remove" ? "strike" : ""}" data-tag="${esc(t)}" data-op="remove">${icon("minus")}外す</button></div>`).join("")}</div>`;
  $("#existing").innerHTML = html;
}
function panel() {
  heading();
  if (compact() && mode && document.activeElement === $("#term")) focusGrid();
  if (mode === "tags") {
    suggestions();
    existing();
  }
  if (mode === "info") infoForm();
  if (mode) summary();
}
function refresh() {
  filterList();
  listing();
  panel();
}

function infoForm() {
  const list = current(),
    single = list.length === 1,
    a = list[0];
  const empty = list.filter((x) => !x.author && !x.url).length,
    dates = list.filter((x) => !x.date).length;
  const field = (k, placeholder) =>
    `<input id="${k}" aria-label="${placeholder}" placeholder="${placeholder}" value="${esc(draft[k] ?? "")}"${k === "date" ? ' type="date"' : ""}${(k === "date" ? !single && !dates : !single && !empty) ? " disabled" : ""}>`;
  $("#infoForm").innerHTML =
    `${single ? `<div class="assetname">${icon(kindIcon[kind])}<strong>${esc(a.title)}</strong><small>${a.file}</small></div>` : ""}
 <div class="group providers">
 <h2>${icon("time")}最近使った配布元</h2>
 ${shops
   .slice(0, 3)
   .map(
     ([author, url, label], i) =>
       `<button class="provider" data-from="${i}" ${!single && !empty ? "disabled" : ""}><span class="initial">${esc(author[0])}</span><div><strong>${esc(author)}</strong><small>${esc(label)}</small></div>${icon("next")}</button>`,
   )
   .join("")}
 <p>${single ? "同じ配布ページを選ぶと、URL と作者が入ります。" : `URL と作者がともに空欄の ${empty} 件だけに入力します。`}</p></div>
 <div class="group inputs">
 <label><span>${icon("url")}配布元 URL</span>${field("url", "https://…")}</label>
 <label><span>${icon("person")}作者・配布者</span>${field("author", "作者・配布者")}</label>
 <label><span>${icon("calendar")}入手日${single ? "" : `<small>未入力の ${dates} 件</small>`}</span></label>
 <div class="dateRow">${field("date", "入手日")}<button data-date="0" ${!single && !dates ? "disabled" : ""}>今日</button><button data-date="-1" ${!single && !dates ? "disabled" : ""}>昨日</button></div>
 <label><span>${icon("note")}${single ? "メモ" : "メモを全件に追記"}</span><textarea id="note" placeholder="${single ? "メモを入力" : "元のメモは残ります"}" rows="2">${esc(draft.note || "")}</textarea></label>
 <div class="chips templates">${["冒頭に使う", "サムネ候補", "次回も使う"].map((t) => `<button data-phrase="${t}">${icon("plus")}${t}</button>`).join("")}</div>
 </div>`;
  syncInfo();
}
function syncInfo() {
  for (const k of ["url", "author", "date", "note"]) draft[k] = $("#" + k).value;
  all(".provider").forEach((b) =>
    b.classList.toggle(
      "active",
      shops[+b.dataset.from][1] === draft.url && shops[+b.dataset.from][0] === draft.author,
    ),
  );
  summary();
}
function nextInfo(x) {
  const single = chosen.size === 1,
    source = single || (!x.author && !x.url);
  return {
    author: source ? draft.author.trim() : x.author,
    url: source ? draft.url.trim() : x.url,
    date: single || !x.date ? draft.date : x.date,
    note: single
      ? draft.note
      : draft.note.trim()
        ? [x.note, draft.note.trim()].filter(Boolean).join("\n")
        : x.note,
  };
}
function changes() {
  if (mode === "tags")
    return current()
      .map((a) => [a, { tags: editedTags(a) }])
      .filter(([a, v]) => JSON.stringify(a.tags) !== JSON.stringify(v.tags));
  if (mode === "info")
    return current()
      .map((a) => [a, nextInfo(a)])
      .filter(([a, v]) => Object.keys(v).some((k) => v[k] !== a[k]));
  return [];
}
function summary() {
  const n = changes().length;
  $("#commit").disabled = !n;
  $("#commit").innerHTML = (n ? n + " 件に保存" : "保存") + cap("⌘ ↩");
  const hint = mode === "info" ? "利用条件の確認状態は引き継ぎません。" : "変更したタグだけを反映します。";
  $("#change").innerHTML =
    mode === "tags" && updates.size
      ? `<div class="patches">${Array.from(updates, ([t, op]) => `<button class="${op === "add" ? "added" : "removed"}" data-revert="${esc(t)}" title="変更を取り消す">${icon(op === "add" ? "plus" : "minus")}<span>${esc(t)}</span>${icon("x")}</button>`).join("")}</div>`
      : hint;
}
function resetDraft() {
  updates.clear();
  keyIndex = -1;
  $("#find").value = "";
  const a = chosen.size === 1 ? current()[0] : null;
  draft = { author: a?.author || "", url: a?.url || "", date: a?.date || "", note: a?.note || "" };
}
function chooseTag(t, op) {
  if (!t) return;
  if (updates.get(t) === op) updates.delete(t);
  else updates.set(t, op);
  keyIndex = -1;
  $("#find").value = "";
  suggestions();
  existing();
  summary();
  refreshGrid();
  $("#fields").scrollTop = 0;
}
function snapshot() {
  undoStack.push({
    files: structuredClone(files),
    shops: structuredClone(shops),
    recent: recent.slice(),
    previous: previous.slice(),
    kind,
    ids: [...chosen],
    cursor,
    filter,
    term: $("#term").value,
  });
  if (undoStack.length > 30) undoStack.shift();
}
function apply() {
  if (mode === "info" && draft.url.trim()) {
    try {
      const u = new URL(draft.url.trim());
      if (!["http:", "https:"].includes(u.protocol) || u.username || u.password) throw Error();
    } catch {
      announce("配布元には公開ページの URL を入力してください");
      $("#url").focus();
      return false;
    }
  }
  const list = changes();
  if (!list.length) return true;
  snapshot();
  if (
    mode === "info" &&
    draft.author.trim() &&
    draft.url.trim() &&
    list.some(([a, v]) => v.url !== a.url || v.author !== a.author)
  ) {
    const url = draft.url.trim(),
      name = draft.author.trim(),
      ix = shops.findIndex((p) => p[1] === url && p[0] === name);
    const record = ix >= 0 ? shops.splice(ix, 1)[0] : [name, url, new URL(url).hostname];
    shops.unshift(record);
  }
  for (const [a, values] of list) Object.assign(a, values);
  const added = Array.from(updates)
    .filter(([, op]) => op === "add")
    .map(([t]) => t);
  if (mode === "tags") {
    previous = added;
    recent = unique([...added, ...recent]);
  }
  const message = list.length + " 件の" + (mode === "tags" ? "タグ" : "素材情報") + "を保存しました";
  mode = "";
  resetDraft();
  refresh();
  focusGrid();
  announce(message + "　⌘Z で戻す");
  return true;
}
function undo() {
  const last = undoStack.pop();
  if (!last) return;
  files.splice(0, files.length, ...last.files);
  shops.splice(0, shops.length, ...last.shops);
  kind = last.kind;
  chosen = new Set(last.ids);
  cursor = last.cursor;
  anchor = cursor;
  filter = last.filter;
  $("#term").value = last.term;
  recent = last.recent;
  previous = last.previous;
  mode = "";
  resetDraft();
  refresh();
  focusGrid();
  reveal();
  announce("直前の保存を取り消しました");
}
function repeat() {
  if (!previous.length || !chosen.size) {
    announce("先に T でタグを追加してください");
    return;
  }
  const list = current().filter((a) => previous.some((t) => !a.tags.includes(t)));
  if (!list.length) {
    announce("すべてに同じタグが付いています");
    focusGrid();
    return;
  }
  snapshot();
  for (const a of list) a.tags = unique([...a.tags, ...previous]);
  const msg = `${list.length} 件に「${shorten(previous.join("・"), 26)}」を追加　⌘Z で戻す`;
  mode = "";
  resetDraft();
  refresh();
  focusGrid();
  reveal();
  announce(msg);
}
function leave() {
  mode = "";
  resetDraft();
  refreshGrid();
  heading();
  focusGrid();
}
function protect(fn) {
  if (!changes().length) {
    fn();
    return;
  }
  dialog.innerHTML = `<h2 id="prompt">変更を保存しますか？</h2><p>${changes().length} 件の素材に未保存の変更があります。</p><div><button id="keep">編集を続ける</button><button id="discard">破棄</button><button id="proceed" class="solid">保存して続ける</button></div>`;
  $("#keep").onclick = () => dialog.close();
  $("#discard").onclick = () => {
    dialog.close();
    leave();
    fn();
  };
  $("#proceed").onclick = () => {
    dialog.close();
    if (apply()) fn();
  };
  dialog.showModal();
}
function edit(name, focus = "") {
  if (!chosen.size) return;
  const open = () => {
    if (name !== mode) {
      mode = name;
      resetDraft();
      panel();
      refreshGrid();
    }
    const input = focus ? $("#" + focus) : null;
    if (input && !input.disabled) {
      input.focus();
      input.select();
    } else focusGrid();
  };
  if (name === mode) open();
  else protect(open);
}
function help() {
  dialog.innerHTML = `<h2 id="prompt">${icon("keyboard")}操作見本の使い方</h2>
 <p>画像左上のチェックで選択に追加。⌘クリックや ⇧クリックも使えます。</p>
 <dl>${[
   ["T", "タグの候補を開く"],
   ["↑ ↓　↩", "検索欄で候補を選択・追加"],
   ["⌘ ↩", "変更を保存して一覧へ"],
   ["Esc", "編集をキャンセル"],
   ["⇧ T", "直前に追加したタグだけを付ける"],
   ["⌘ Z", "前の保存を元に戻す"],
   ["E　U　M", "素材情報・配布元・メモ"],
   ["⌘ F", "一覧を検索"],
   ["⇧ ⌘ M", "通常・コンパクトを切り替える"],
 ]
   .map(([k, t]) => `<dt>${cap(k)}</dt><dd>${t}</dd>`)
   .join("")}</dl>
 <p>この見本の中だけで試せます。実在の素材や台帳には接続せず、再読み込みで最初の状態に戻ります。</p>
 <div><button id="restart">見本に戻す</button><button class="solid" id="ok">閉じる</button></div>`;
  $("#ok").onclick = () => dialog.close();
  $("#restart").onclick = () => location.reload();
  dialog.showModal();
  $("#ok").focus();
}

function reveal() {
  if (!chosen.size) return;
  $('[data-id="' + cursor + '"]')?.scrollIntoView({ block: "nearest" });
}
function select(id, extend = false, toggle = false) {
  const ids = visible.map((a) => a.id);
  if (!ids.includes(id)) return;
  if (extend) {
    const a = Math.max(0, ids.indexOf(anchor)),
      b = ids.indexOf(id);
    chosen = new Set(ids.slice(Math.min(a, b), Math.max(a, b) + 1));
  } else if (toggle) {
    if (!chosen.has(id)) chosen.add(id);
    else if (chosen.size > 1) chosen.delete(id);
    anchor = id;
  } else {
    chosen = new Set([id]);
    anchor = id;
  }
  cursor = chosen.has(id) ? id : [...chosen].at(-1);
  resetDraft();
  refreshGrid();
  panel();
  focusGrid();
  reveal();
}
function browse(k, f = "all") {
  kind = k;
  filter = f;
  chosen.clear();
  cursor = anchor = -1;
  $("#term").value = "";
  $("#results").scrollTop = 0;
  if (compact()) mode = "";
  filterList();
  resetDraft();
  listing();
  panel();
  focusGrid();
}
function multiple() {
  if (chosen.size === visible.length) {
    select(cursor);
    return;
  }
  chosen = new Set(visible.map((a) => a.id));
  cursor = anchor = visible[0].id;
  resetDraft();
  refreshGrid();
  panel();
  focusGrid();
}
function move(k, extend) {
  if (!chosen.size || (compact() && mode)) return;
  const ix = visible.findIndex((a) => a.id === cursor),
    cols = kind === 1 ? 1 : getComputedStyle($(".tiles")).gridTemplateColumns.split(" ").length;
  const n = ix + { ArrowUp: -cols, ArrowLeft: -1, ArrowDown: cols, ArrowRight: 1 }[k];
  if (visible[n]) protect(() => select(visible[n].id, extend));
}
function switchMode() {
  mini = !mini;
  theme();
  if (!mode) {
    focusGrid();
    reveal();
  }
}
function guardSearch() {
  if (changes().length) {
    $("#term").blur();
    protect(() => $("#term").focus());
  }
}
$("#term").onfocus = guardSearch;
$("#term").oninput = () => {
  if (changes().length) return;
  if (compact()) mode = "";
  filterList();
  resetDraft();
  listing();
  panel();
};
$("#find").oninput = () => {
  keyIndex = -1;
  suggestions();
};
$("#infoForm").oninput = syncInfo;
document.addEventListener("click", (e) => {
  const b = e.target.closest("button");
  if (!b || b.disabled || dialog.open || b.closest("dialog")) return;
  const d = b.dataset;
  if (d.kind !== undefined) return protect(() => browse(+d.kind));
  if (d.filter) return protect(() => browse(kind, d.filter));
  if (d.id !== undefined) {
    const toggle = e.ctrlKey || e.metaKey || !!e.target.closest("[data-check]");
    return protect(() => select(+d.id, e.shiftKey, toggle));
  }
  if (d.tag !== undefined) {
    chooseTag(d.tag, d.op);
    return;
  }
  if (d.revert !== undefined) {
    chooseTag(d.revert, updates.get(d.revert));
    return;
  }
  if (d.from !== undefined) {
    const [author, url] = shops[+d.from];
    $("#url").value = url;
    $("#author").value = author;
    syncInfo();
    return;
  }
  if (d.date !== undefined) {
    $("#date").value = dateOf(+d.date);
    syncInfo();
    return;
  }
  if (d.phrase) {
    const note = $("#note");
    note.value = [note.value, d.phrase].filter(Boolean).join("\n");
    syncInfo();
    note.focus();
    return;
  }
  switch (b.id) {
    case "tags":
      return edit("tags");
    case "info":
      return edit("info");
    case "close":
    case "cancel":
      return leave();
    case "clear":
      $("#find").value = "";
      keyIndex = -1;
      suggestions();
      $("#find").focus();
      return;
    case "commit":
      return apply();
    case "repeat":
      return protect(repeat);
    case "undo":
      return protect(undo);
    case "mini":
      return switchMode();
    case "theme":
      light = !light;
      theme();
      return;
    case "every":
      return protect(multiple);
    case "all":
      return protect(() => browse(kind));
    case "reset":
      return protect(() => location.reload());
    case "help":
      return help();
  }
});
document.addEventListener("compositionstart", () => (composing = true));
document.addEventListener("compositionend", () => (composing = false));
document.addEventListener("keydown", (e) => {
  if (e.isComposing || composing || e.keyCode === 229 || dialog.open || e.altKey) return;
  const k = e.key,
    cmd = e.metaKey || e.ctrlKey,
    up = k.toUpperCase(),
    typed = e.target.matches("input,textarea");
  const run = (fn) => {
    e.preventDefault();
    if (!e.repeat) fn();
  };
  if (cmd && k === "Enter" && mode) return run(apply);
  if (k === "Escape")
    return run(() => {
      if (e.target === $("#term")) {
        focusGrid();
        return;
      }
      if (mode === "tags" && $("#find").value) {
        $("#find").value = "";
        keyIndex = -1;
        suggestions();
        return;
      }
      if (mode) leave();
    });
  if (e.target === $("#find")) {
    const opts = all("#candidates .suggest");
    if (["ArrowDown", "ArrowUp", "ArrowLeft", "ArrowRight"].includes(k) && !cmd) {
      if ($("#find").value && (k === "ArrowLeft" || k === "ArrowRight")) return;
      e.preventDefault();
      const dir = k === "ArrowDown" || k === "ArrowRight" ? 1 : -1;
      if (opts.length)
        keyIndex =
          keyIndex < 0 ? (dir > 0 ? 0 : opts.length - 1) : (keyIndex + dir + opts.length) % opts.length;
      indicate();
      return;
    }
    if (k === "Enter")
      return run(() => {
        const button = opts[Math.max(0, keyIndex)];
        if (button) {
          chooseTag(button.dataset.tag, "add");
          $("#find").focus();
        }
      });
    return;
  }
  if (typed) {
    if (e.target === $("#term") && k === "Enter") run(focusGrid);
    return;
  }
  if (cmd) {
    if (up === "Z" && !e.shiftKey) return run(() => protect(undo));
    if (up === "A" && visible.length)
      return run(() =>
        protect(() => {
          chosen.clear();
          multiple();
        }),
      );
    if (up === "F")
      return run(() =>
        protect(() => {
          if (mode && compact()) leave();
          $("#term").focus();
          $("#term").select();
        }),
      );
    if (up === "M" && e.shiftKey) return run(switchMode);
    return;
  }
  if (up === "T" && e.shiftKey) return run(() => protect(repeat));
  if (k.startsWith("Arrow") && !(compact() && mode)) {
    e.preventDefault();
    move(k, e.shiftKey);
    return;
  }
  if (e.shiftKey) return;
  if (up === "T") return run(() => edit("tags", "find"));
  if (["E", "M", "U"].includes(up))
    return run(() => edit("info", up === "M" ? "note" : up === "U" ? "url" : ""));
});
filterList();
resetDraft();
theme();
listing();
panel();
if (start.includes("sample")) {
  chooseTag("背景", "add");
  chooseTag("候補", "remove");
}
if (start.includes("form") && mode === "info") {
  $('#infoForm [data-from="0"]').click();
  $('#infoForm [data-date="0"]').click();
  $("#infoForm [data-phrase]").click();
  $("#note").blur();
}
if (start.includes("again")) {
  chooseTag("背景", "add");
  chooseTag("候補", "remove");
  apply();
  select(3);
  repeat();
}
