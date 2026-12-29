const palettes = [
  ["528ac6", "f5d6c4", "626fa4", "344973", "51aeba", "145682", "fff2c8"],
  ["8584c6", "ffb486", "b77392", "614680", "e09588", "55508d", "ffe8be"],
  ["4e98c2", "daf5ea", "679da9", "245a74", "6bcccb", "15768c", "fff4cd"],
  ["333b72", "c692c5", "6a6195", "30335d", "9683bb", "2b4170", "fff0d1"],
  ["ed9179", "ffddd0", "b37c90", "74416a", "ea8b78", "8c4780", "fff3cc"],
  ["283b66", "6588ad", "43527c", "252445", "3a729b", "262f59", "c7e3f4"],
  ["739fc5", "fce7bb", "819ea1", "395370", "6ec2ba", "285979", "ffedb8"],
];
function art(n, frame = 0, place = "") {
  let seed = (n + 2) * 143,
    ran = () => (seed = (seed * 16807) % 2147483647) / 2147483647;
  const [sky, mist, mtn, ink, sea, deep, light] = palettes[n % 7].map((s) => "#" + s);
  let id = place + "g" + n + "f" + frame,
    sx = 54 + ran() * 208,
    sy = 44 + ran() * 33,
    x = 65 + ran() * 184 + frame * 5;
  const band = (name, a, b) =>
    `<linearGradient id="${id + name}" x2="0" y2="1"><stop stop-color="${a}"/><stop offset="1" stop-color="${b}"/></linearGradient>`;
  const times = (c, f) => Array.from({ length: c }, (_, i) => f(i)).join("");
  const coast = (start, c, offset) =>
    `<path fill="${c}" d="M-5 106${times(30, (i) => `L${i * 12} ${start - 12 * Math.sin(i * 0.48 + offset) - ran() * 15}`)}V111H-5Z"/>`;
  const bird = `<path d="M-10 0Q-2 0 0 5Q4 -2 11 -3Q5 0 0 7Z" fill="${ink}"/>`;
  const boat = `<g transform="translate(${x} 125) scale(${0.7 + ran() * 0.45})"><path d="M-23 0H21L14 6H-16Z" fill="${ink}"/><path d="M-2 -4V-51Q-8 -27 -23 -4Z" fill="#fff5e0"/><path d="M1 -4L1 -44L20 -4Z" fill="#fb987d"/><path d="M-17 8h34l-9 3h-20Z" fill="${ink}" opacity=".38"/></g>`;
  const beacon = `<g transform="translate(${n % 2 ? 53 : 267} 109)"><path d="M-9 0L-5 -45H5L9 0Z" fill="#ffeed3"/><path d="M-8 -15H8L7 -26H-7ZM-7 -41H7V-50H-7Z" fill="#db6661"/><path d="M-9 -49L0 -56L9 -49ZM-10 -40H10V-37H-10Z" fill="${ink}"/><rect y="-47" x="-4" width="8" height="5" fill="${light}"/></g>`;
  return `<svg viewBox="0 0 320 180" preserveAspectRatio="xMidYMid slice" aria-hidden="true"><defs>${band("a", sky, mist)}${band("b", sea, deep)}</defs><rect width="320" height="110" fill="url(#${id}a)"/>
 <circle cx="${sx}" cy="${sy}" r="40" fill="${light}" opacity=".12"/><circle cx="${sx}" cy="${sy}" r="25" fill="${light}"/>
 ${times(29, () => `<ellipse cx="${ran() * 350}" cy="${ran() * 68 + 19}" rx="${ran() * 59}" ry="${ran() * 2.8}" fill="${light}" opacity=".23"/>`)}
 ${coast(96, mtn, n)}${coast(111, ink, n + 4)}
 <path fill="url(#${id}b)" d="M0 106H320V180H0Z"/>
 ${times(110, (i) => `<rect x="${i < 40 ? sx + (ran() - 0.52) * 68 : ran() * 321}" y="${107 + ran() * 72}" width="${3 + ran() * 24}" height="${ran() * 1.6 + 0.4}" opacity="${i < 40 ? 0.6 : ran() * 0.4}" fill="${light}"/>`)}
 ${n % 3 === 1 ? beacon : n % 3 === 2 ? boat + beacon : boat}
 <path fill="${ink}" d="M0 116V${n % 2 ? 72 : 105}L26 98L45 97L74 106L86 112ZM320 115L230 111L243 104L269 99L296 95L320 ${n % 2 ? 105 : 67}Z"/>
 <path fill="${ink}" d="M0 180V${136 + ran() * 36}L37 160L47 156L79 166L120 180M320 180V${127 + ran() * 49}L285 150L265 155L260 166L190 180"/>
 ${times(4, (i) => `<g transform="translate(${(n % 2 ? 210 : 56) + ran() * 70 + frame * 3} ${18 + ran() * 45}) scale(${0.4 + ran() * 0.45})">${bird}</g>`)}
 </svg>`;
}
function wave(k, bgm) {
  let s = 4678 + k * 3799,
    r = () => (s = (s * 16807) % 2147483647) / 2147483647;
  let p = "",
    peaks = Array.from({ length: 1 + (k % 4) }, (_, i) => [
      i / (1 + (k % 4)) + 0.02 + r() * 0.11,
      4 + 14 * r(),
    ]);
  for (let j = 0; j < 116; j++) {
    let x = j / 116,
      amp = bgm
        ? 0.73 + 0.2 * Math.sin(x * 32) + 0.08 * Math.sin(x * 70)
        : Math.min(
            1,
            peaks.reduce(
              (a, [at, d]) => a + (x >= at ? Math.exp(-(x - at) * d) : Math.exp((x - at) * 70)),
              0,
            ),
          );
    let y = 1 + Math.floor(amp * (6 + 12 * r()));
    p += "M" + (2 + j * 3) + " " + (18 - y) + "v" + 2 * y;
  }
  return `<svg class="waveform" aria-hidden="true" viewBox="0 0 348 36" preserveAspectRatio="none"><path stroke-width="1.9" d="${p}"/></svg>`;
}

const $ = (s) => document.querySelector(s),
  all = (s) => Array.from(document.querySelectorAll(s));
const icon = (id) => `<svg aria-hidden="true"><use href="#i-${id}"/></svg>`;
const esc = (v) =>
  String(v)
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;");
all("[data-i]").forEach((el) => (el.outerHTML = icon(el.dataset.i)));
const kinds = ["画像", "音声", "動画"],
  kindIcon = ["photo", "wave", "clip"];
const titles = [
  [
    "潮風の朝",
    "薄暮の灯台",
    "岬の灯台",
    "月夜の海",
    "夕映えの港",
    "夜明け前",
    "夏の水平線",
    "沖へ向かう船",
    "茜色の空",
    "白い帆",
    "風待ちの午後",
    "冬の小島",
  ],
  [
    "朝の切符",
    "小さな水音",
    "海岸通り",
    "ページをめくる",
    "風の音",
    "コトン",
    "夕方の散歩",
    "遠い港",
    "帰り道",
  ],
  ["灯台の明かり", "水平線の雲", "夕暮れの波", "船出", "青い入り江", "凪いだ海"],
];
const defaults = { info: "E", source: "U", tags: "T", note: "M", license: "L", works: "W" };
const names = {
  info: "素材情報を編集",
  source: "配布元 URL",
  tags: "タグ",
  note: "メモ",
  license: "利用条件",
  works: "使用作品",
};
const reserved = {
  ...{
    S: "お気に入り",
    X: "撮影映像のNG",
    Space: "プレビュー",
    Enter: "作品を開く",
    Escape: "戻る",
    Tab: "移動",
  },
  "⌘I": "詳細",
  "⌘F": "検索",
  "⇧⌘S": "検索条件",
  "⇧⌘M": "表示切替",
  "⌃⌥Space": "呼び出し",
  "⌘↩": "保存",
};
const keys = Object.fromEntries(
  Object.entries(defaults).map(([id, k]) => [id, { key: k, code: "Key" + k, pos: false }]),
);
const wnames = ["潮風の散歩道", "港町の一日", "夏の旅だより", "海の見える駅"];
const albums = titles.map((a, kind) =>
  a.map((name, i) => {
    let file =
      ["sea_art", "sound", "ocean"][kind] + "_" + ("0" + (i + 1)).slice(-2) + [".png", ".wav", ".mov"][kind];
    let list =
      kind === 0
        ? [
            "海、朝、帆船",
            "海、夕暮れ、背景",
            "海、灯台、背景",
            "夜、月、帆船",
            "海、夕暮れ、灯台",
            "夜、冬、背景",
          ]
        : kind === 1
          ? ["BGM、日常", "SE、水", "BGM、海", "SE、紙"]
          : ["海、灯台", "雲、空", "波、夕暮れ"];
    let uses = [1, 2, 3, 1, 0, 1, 0, 0, 2][i % 9];
    return {
      i,
      kind,
      title: name,
      file,
      author: ["風待ち工房", "灯台舎", "さざなみ文庫"][i % 3],
      tags: list[i % list.length],
      source: i % 4 === 3 ? "" : "https://example.com/" + ["art", "sound", "movie"][kind] + "/" + (i + 101),
      note: i === 1 ? "旅動画のエンディング候補。右側に文字を重ねる。" : i === 0 ? "導入で使う。" : "",
      date: "2026-05-" + (24 - i),
      fav: [1, 4, 7].includes(i),
      review: i % 3 === 1 ? "要クレジット" : "未確認",
      license: i % 3 === 1 ? "概要欄に作者名と配布元を記載。" : "",
      uses: wnames.slice(0, uses),
      seconds: kind === 1 ? [105, 0.28, 123, 0.7, 12, 0.1, 196, 84, 96][i] : [5, 8, 10, 26, 3, 9][i % 6],
      art: [0, 1, 2, 3, 4, 5, 6, 9, 11, 8, 13, 17][i] + kind * 2,
    };
  }),
);
let kind = location.hash.includes("audio") ? 1 : 0,
  mini = location.hash.includes("mini") || innerWidth < 630,
  light = location.hash.includes("light"),
  show = !mini || location.hash.includes("detail"),
  filter = "all",
  picked = 1,
  visible = [],
  timer;
const dlg = $("dialog"),
  app = $(".app");
const selected = () => visible.find((a) => a.i === picked);
const cap = (k) => `<kbd>${esc(k)}</kbd>`;
function badge(id) {
  let k = keys[id];
  return k?.key ? cap(k.key) : "";
}
function time(a) {
  return a.seconds < 1
    ? a.seconds + "秒"
    : Math.floor(a.seconds / 60) + ":" + String(a.seconds % 60).padStart(2, "0");
}
function imageCard(a, place = "") {
  return `<div class="poster">${a.kind === 1 ? wave(a.i, a.seconds > 15) : art(a.art, 0, place)}${a.kind ? "<time>" + time(a) + "</time>" : ""}${a.fav && !place ? '<span class="marked fav">' + icon("star") + "</span>" : ""}</div>`;
}
function detect(a, id) {
  if (id === "all") return true;
  if (id === "fav") return a.fav;
  if (id === "missing") return !a.source;
  if (id === "used") return !!a.uses.length;
  if (id === "review") return a.review === "未確認";
  return a.tags
    .split(/[、,]/)
    .map((t) => t.trim())
    .includes(id.slice(4));
}
const menus = [
  ["all", "stack", "すべての素材"],
  ["fav", "star", "お気に入り"],
  ["used", "work", "使用済み"],
  ["missing", "url", "配布元未登録"],
  ["review", "shield", "利用条件未確認"],
];
function sideButton([id, ic, label]) {
  return `<button data-filter="${esc(id)}" class="${filter === id ? "active" : ""} ${id === "fav" ? "star" : ""}">${icon(ic)}<span>${esc(label)}</span><small>${albums[kind].filter((a) => detect(a, id)).length}</small></button>`;
}
function render() {
  const items = albums[kind],
    text = $("#term").value.normalize("NFKC").toLowerCase().trim().split(/\s+/);
  visible = items.filter(
    (a) =>
      detect(a, filter) &&
      text.every((k) =>
        [a.title, a.file, a.note, a.tags, a.author, a.source]
          .join(" ")
          .normalize("NFKC")
          .toLowerCase()
          .includes(k),
      ),
  );
  if (!selected()) picked = visible[0]?.i ?? null;
  app.classList.toggle("mini", mini);
  document.documentElement.dataset.theme = light ? "dawn" : "main";
  $("#mini").innerHTML = icon(mini ? "expand" : "min");
  $("#theme").innerHTML = icon(light ? "moon" : "sun");
  $("#tabs").innerHTML = kinds
    .map(
      (s, i) =>
        `<button class="${kind === i ? "on" : ""}" data-kind="${i}">${icon(kindIcon[i])}${s}</button>`,
    )
    .join("");
  const tags = Array.from(
    new Set(
      items.flatMap((a) =>
        a.tags
          .split(/[、,]/)
          .map((t) => t.trim())
          .filter(Boolean),
      ),
    ),
  );
  $("#side").innerHTML =
    "<h3>ライブラリ</h3>" +
    menus.map(sideButton).join("") +
    "<h3>タグ</h3>" +
    tags.map((t) => sideButton(["tag:" + t, "tag", t])).join("");
  $("#heading").textContent =
    filter === "all" ? kinds[kind] : (menus.find((m) => m[0] === filter)?.[2] ?? filter.slice(4));
  $("#detailToggle").classList.toggle("on", show);
  $("#only").classList.toggle("marked", filter === "fav");
  $("#count").textContent = visible.length + " 件";
  $("#results").innerHTML = visible.length
    ? `<div class="${kind === 1 ? "audios" : "tiles"}">${visible
        .map((a) => {
          const pickedClass = a.i === picked ? " picked" : "";
          if (kind === 1)
            return `<button data-id="${a.i}" class="sound${pickedClass}"><div class="item"><span class="badge">${icon("wave")}</span><div><b>${esc(a.title || a.file)}</b><small>${a.file}</small></div></div>${wave(a.i, a.seconds > 15)}<time>${time(a)}</time><span class="${a.fav ? "marked" : ""}">${icon("star")}</span></button>`;
          return `<button class="media${pickedClass}" data-id="${a.i}">${imageCard(a)}<div class="caption"><div class="meta"><b>${esc(a.title || a.file)}</b><small>${a.file.split(".")[1].toUpperCase()}</small></div></div></button>`;
        })
        .join("")}</div>`
    : '<div class="empty">条件に合う素材がありません<button id="all">すべて表示</button></div>';
  $("#footer").innerHTML =
    `<span id="state">${cap("↑ ↓ ← →")} 選択</span><span>${badge("info")} 編集</span><span>${badge("source")} 配布元</span><span>${badge("note")} メモ</span><span>${badge("license")} 利用条件</span><span>${cap("S")} お気に入り</span>`;
  detail();
}
function detail() {
  $("#panel").hidden = !show;
  const a = selected();
  $("#move").hidden = !a;
  if (!a) {
    $("#fields").innerHTML = '<div class="empty">選択なし</div>';
    return;
  }
  const index = visible.indexOf(a);
  $("#prev").disabled = index === 0;
  $("#next").disabled = index === visible.length - 1;
  $("#offset").textContent = index + 1 + " / " + visible.length;
  const field = (id, ic, content) =>
    `<button class="field" data-do="${id}"><div class="flabel">${icon(ic)}${names[id]}${badge(id)}</div><div class="value">${content || '<span class="muted">未登録</span>'}</div></button>`;
  $("#fields").innerHTML =
    `<button class="large" data-do="preview" aria-label="プレビュー">${imageCard(a, "p")}<span>${icon("expand")}</span></button>
 <div class="name"><div><strong>${esc(a.title || a.file)}</strong><small>${a.file}　·　${kinds[kind]}</small></div><button title="お気に入り　S" data-do="fav" class="${a.fav ? "marked" : ""}">${icon("star")}${cap("S")}</button></div>
 <button class="primary" data-do="info">${icon("edit")}素材情報を編集${badge("info")}</button>
 <button class="license" data-do="license">${icon("shield")}利用条件 <small>${esc(a.review)}</small>${badge("license")}</button>
 <div class="metadata">
 ${field("source", "url", esc(a.source))}
 ${field(
   "tags",
   "tag",
   a.tags
     .split(/[、,]/)
     .filter((t) => t.trim())
     .map((t) => '<span class="pill">' + esc(t) + "</span>")
     .join(""),
 )}
 ${field("note", "note", esc(a.note))}
 </div>
 <button class="field works" data-do="works" ${!a.uses.length ? "disabled" : ""}><div class="flabel">${icon("work")}使用作品　${a.uses.length}件${a.uses.length ? badge("works") : ""}</div>
 ${a.uses.map((w) => '<div class="history">' + esc(w) + icon("next") + "</div>").join("")}</button>`;
}
function announce(message) {
  clearTimeout(timer);
  $("#toast").textContent = message;
  $("#toast").hidden = false;
  timer = setTimeout(() => ($("#toast").hidden = true), 1500);
}
function focusList() {
  $("#results").focus({ preventScroll: true });
  $(".picked")?.scrollIntoView({ block: "nearest" });
}
function move(delta) {
  const n = visible.length;
  if (!n) return;
  picked = visible[Math.min(n - 1, Math.max(0, visible.indexOf(selected()) + delta))].i;
  render();
  if (!show || app.clientWidth > 805) focusList();
}
function toggleDetail() {
  show = !show;
  render();
  if (!show) focusList();
}
function flipMini() {
  mini = !mini;
  show = !mini;
  render();
}
function clearList() {
  filter = "all";
  $("#term").value = "";
  $("#results").scrollTop = 0;
  render();
}

const fields = {
  title: "表示名",
  tags: "タグ",
  author: "作者・配布者",
  source: "配布元 URL",
  date: "入手日",
  note: "メモ",
};
let current = "",
  record = "",
  workIndex = 0;
function row(a, k) {
  return `<label class="editrow"><span>${fields[k]}</span>${k === "note" ? `<textarea id="f-note" rows="3">${esc(a.note)}</textarea>` : `<input id="f-${k}" autocomplete="off" value="${esc(a[k])}" placeholder="${k === "source" ? "https://example.com/…" : "未登録"}">`}</label>`;
}
function sheet(title, iconId, body, actions) {
  dlg.innerHTML = `<div class="dhead"><h2 id="modal-title">${icon(iconId)}${esc(title)}</h2><button data-dismiss aria-label="閉じる">${cap("Esc")}${icon("x")}</button></div><article>${body}</article><div class="dfoot">${actions}</div>`;
  if (!dlg.open) dlg.showModal();
}
function closeSheet() {
  record = "";
  current = "";
  dlg.close();
  focusList();
}
const buttons = `<button data-dismiss>キャンセル</button><button class="commit" id="commit">保存 ${cap("⌘ ↩")}</button>`;
function run(id) {
  const a = selected();
  if (!a) return announce("先に素材を選んでください");
  if (id === "fav") {
    a.fav = !a.fav;
    render();
    return;
  }
  if (id === "works" && !a.uses.length) return announce("この素材の使用作品はありません");
  current = id;
  if (id === "preview") {
    sheet(
      a.title || a.file,
      "expand",
      imageCard(a, "big") + "<p>操作見本では静止画・波形を表示します。</p>",
      "<button data-dismiss>閉じる</button>",
    );
  } else if (id === "license") {
    sheet(
      "利用条件",
      "shield",
      `<b>${esc(a.title || a.file)}</b><p>この操作見本では確認状況とメモを試せます。</p><label class="editrow"><span>確認状況</span><select id="review">${["未確認", "確認済み", "要クレジット", "再確認"].map((v) => `<option ${a.review === v ? "selected" : ""}>${v}</option>`).join("")}</select></label><label class="editrow"><span>条件のメモ</span><textarea id="license" rows="4">${esc(a.license)}</textarea></label>`,
      buttons,
    );
    $("#review").focus();
  } else if (id === "works") {
    workIndex = 0;
    sheet(
      "使用作品",
      "work",
      `<p>${esc(a.title || a.file)} を使った作品</p>${a.uses.map((w, i) => `<button class="wrow" data-work="${i}">${icon("film")}${esc(w)}${icon("next")}</button>`).join("")}`,
      `<span>${cap("↑ ↓")} 選択　${cap("↩")} 開く</span><button data-dismiss>一覧に戻る</button>`,
    );
    $(".wrow").focus();
  } else {
    current = "info";
    sheet(
      "素材情報を編集",
      "edit",
      `<p>${a.file}　·　この見本の中だけに保存されます。</p>${Object.keys(fields)
        .map((k) => row(a, k))
        .join("")}<p id="warn" role="alert"></p>`,
      buttons,
    );
    const target = $("#f-" + (id === "info" ? "title" : id));
    target.focus();
    target.select();
  }
}
function save() {
  let a = selected();
  if (current === "license") {
    a.review = $("#review").value;
    a.license = $("#license").value;
  } else if (current === "info") {
    const value = $("#f-source").value.trim();
    if (value && !/^https?:\/\/\S+$/i.test(value)) {
      $("#warn").textContent = "配布元 URL は https:// などで始めてください";
      $("#f-source").focus();
      return;
    }
    for (let id in fields) a[id] = $("#f-" + id).value.trim();
  } else return;
  closeSheet();
  render();
  announce("見本に保存しました");
}
function showConfig() {
  current = "config";
  const list = Object.keys(defaults)
    .map(
      (id) =>
        `<div class="krow"><span>${names[id]}</span><button data-key="${id}">${record === id ? "キーを押す" : keys[id].key || "未設定"}</button><button class="pos" data-pos="${id}" aria-label="${names[id]}の文字・位置を切り替え">${keys[id].pos ? "位置" : "文字"}</button><button data-remove="${id}" aria-label="${names[id]}の割り当て解除">${icon("x")}</button></div>`,
    )
    .join("");
  sheet(
    "素材の詳細のキー設定",
    "keyboard",
    `<p>割り当てをクリックして、使いたい文字キーを押します。文字と物理位置を切り替えられます。</p>${list}<p id="conflict">${record ? "Esc で入力を中止" : "変更はこの見本を閉じるまで有効です。"}</p>`,
    `<button id="restore">初期値に戻す</button><button class="commit" data-dismiss>完了</button>`,
  );
}
function remap(e) {
  if (e.key === "Escape") {
    record = "";
    showConfig();
    return;
  }
  if (["Shift", "Meta", "Control", "Alt"].includes(e.key)) return;
  const letter = e.key.toUpperCase();
  if (e.altKey || e.ctrlKey || e.metaKey || e.shiftKey || !/^[A-Z0-9]$/.test(letter)) {
    $("#conflict").textContent = "見本では英字・数字の単独キーを指定できます。";
    return;
  }
  const hit = Object.keys(keys).find(
    (id) =>
      id !== record && keys[id].key && (keys[id].key === letter || (keys[id].code === e.code && e.code)),
  );
  const busy = reserved[letter] || (hit && names[hit]);
  if (busy) {
    $("#conflict").textContent = busy + " と重複しています。別のキーを押してください。";
    return;
  }
  keys[record] = { key: letter, code: e.code, pos: keys[record].pos };
  record = "";
  render();
  showConfig();
}
$("#term").oninput = () => {
  render();
  $("#results").scrollTop = 0;
};
dlg.oncancel = (e) => {
  e.preventDefault();
  closeSheet();
};
document.addEventListener("click", (e) => {
  const b = e.target.closest("button");
  if (!b) return;
  let d = b.dataset;
  if (d.dismiss !== undefined) {
    closeSheet();
    return;
  }
  if (d.key) {
    record = d.key;
    showConfig();
    return;
  }
  if (d.pos) {
    keys[d.pos].pos = !keys[d.pos].pos;
    record = "";
    showConfig();
    return;
  }
  if (d.remove) {
    keys[d.remove] = { key: "", code: "", pos: false };
    record = "";
    render();
    showConfig();
    return;
  }
  if (d.work) {
    current = "workPreview";
    workIndex = +d.work;
    const a = selected();
    sheet(
      a.uses[workIndex],
      "film",
      `<div class="poster">${art(workIndex + 4, 0, "usage")}</div><p>使用素材　${esc(a.title || a.file)}</p>`,
      '<button id="backWorks">使用作品に戻る</button><button data-dismiss>閉じる</button>',
    );
    return;
  }
  if (d.do) return run(d.do);
  if (d.kind !== undefined) {
    kind = +d.kind;
    picked = 0;
    if (app.clientWidth <= 805) show = false;
    clearList();
    return;
  }
  if (d.filter) {
    filter = d.filter;
    render();
    $("#results").scrollTop = 0;
    return;
  }
  if (d.id !== undefined) {
    picked = +d.id;
    render();
    focusList();
    return;
  }
  switch (b.id) {
    case "mini":
      return flipMini();
    case "theme":
      light = !light;
      return render();
    case "only":
      filter = filter === "fav" ? "all" : "fav";
      return render();
    case "close":
    case "detailToggle":
      return toggleDetail();
    case "all":
      return clearList();
    case "reset":
      return location.reload();
    case "prev":
      return move(-1);
    case "next":
      return move(1);
    case "config":
      return showConfig();
    case "commit":
      return save();
    case "restore":
      for (let id in defaults) keys[id] = { key: defaults[id], code: "Key" + defaults[id], pos: false };
      record = "";
      render();
      return showConfig();
    case "backWorks":
      return run("works");
  }
});
let composing = false;
document.addEventListener("compositionstart", () => (composing = true));
document.addEventListener("compositionend", () => (composing = false));
document.addEventListener("keydown", (e) => {
  if (e.isComposing || composing || e.keyCode === 229) return;
  const k = e.key,
    meta = e.metaKey || e.ctrlKey,
    cmd = k.toUpperCase(),
    eat = () => e.preventDefault();
  if (dlg.open) {
    if (record) {
      eat();
      remap(e);
      return;
    }
    if (k === "Escape") {
      eat();
      if (current === "workPreview") run("works");
      else closeSheet();
      return;
    }
    if (meta && k === "Enter" && !e.repeat) {
      eat();
      save();
      return;
    }
    if (current === "works" && k === "Enter" && e.target.matches(".wrow")) {
      eat();
      e.target.click();
      return;
    }
    if (current === "preview" && k === " ") {
      eat();
      closeSheet();
      return;
    }
    if (current === "works" && (k === "ArrowUp" || k === "ArrowDown")) {
      eat();
      const buttons = all(".wrow");
      const i = buttons.indexOf(document.activeElement);
      buttons[Math.max(0, Math.min(buttons.length - 1, i + (k === "ArrowUp" ? -1 : 1)))].focus();
    }
    return;
  }
  if (e.target.id === "term") {
    if (k === "Escape" || k === "Enter") {
      eat();
      focusList();
    }
    return;
  }
  if (e.altKey) return;
  if (meta) {
    if (cmd === "I" && !e.shiftKey) {
      eat();
      toggleDetail();
    }
    if (cmd === "M" && e.shiftKey) {
      eat();
      flipMini();
    }
    if (cmd === "F" && !e.shiftKey) {
      eat();
      if (app.clientWidth <= 805 && show) toggleDetail();
      $("#term").select();
    }
    return;
  }
  if (e.shiftKey) return;
  if (k === "Escape" && show) {
    eat();
    toggleDetail();
    return;
  }
  if (!visible.length) return;
  if (k.startsWith("Arrow")) {
    eat();
    const columns =
      kind === 1 || (show && app.clientWidth <= 805)
        ? 1
        : getComputedStyle($(".tiles")).gridTemplateColumns.split(" ").length;
    return move({ ArrowLeft: -1, ArrowRight: 1, ArrowUp: -columns, ArrowDown: columns }[k] || 0);
  }
  if (e.repeat) return;
  if (k === " " && e.target.tagName === "BUTTON" && e.target.matches(":focus-visible")) return;
  if (k === " ") {
    eat();
    run("preview");
    return;
  }
  if (cmd === "S") {
    eat();
    run("fav");
    return;
  }
  let match = Object.keys(keys).filter(
    (id) => keys[id].key && (keys[id].pos ? keys[id].code === e.code : keys[id].key === cmd),
  );
  if (match.length === 1) {
    eat();
    run(match[0]);
  }
});
render();
if (location.hash.includes("edit")) run("source");
if (location.hash.includes("keys")) showConfig();
