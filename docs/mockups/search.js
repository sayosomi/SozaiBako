const palettes = [
  ["528ac6", "f5d6c4", "626fa4", "344973", "51aeba", "145682", "fff2c8"],
  ["8584c6", "ffb486", "b77392", "614680", "e09588", "55508d", "ffe8be"],
  ["4e98c2", "daf5ea", "679da9", "245a74", "6bcccb", "15768c", "fff4cd"],
  ["333b72", "c692c5", "6a6195", "30335d", "9683bb", "2b4170", "fff0d1"],
  ["ed9179", "ffddd0", "b37c90", "74416a", "ea8b78", "8c4780", "fff3cc"],
  ["283b66", "6588ad", "43527c", "252445", "3a729b", "262f59", "c7e3f4"],
  ["739fc5", "fce7bb", "819ea1", "395370", "6ec2ba", "285979", "ffedb8"],
];
function art(n, frame = 0) {
  let seed = (n + 2) * 143,
    ran = () => (seed = (seed * 16807) % 2147483647) / 2147483647;
  const [sky, mist, mtn, ink, sea, deep, light] = palettes[n % 7].map((s) => "#" + s);
  let id = "g" + n + "f" + frame,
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

const $ = (q) => document.querySelector(q),
  all = (q) => [...document.querySelectorAll(q)];
const icon = (id) => `<svg aria-hidden="true"><use href="#i-${id}"/></svg>`;
const safe = (s) =>
  String(s)
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;");
all("[data-i]").forEach((el) => (el.outerHTML = icon(el.dataset.i)));
const sizes = ["3840 × 2160", "2160 × 3840", "1920 × 1080", "1080 × 1920", "1280 × 720", "不明"];
const pixels = [8294400, 8294400, 2073600, 2073600, 921600, null];
const names = ["音声", "動画", "撮影映像", "作品"];
const order = ["標準順", "短い順", "長い順", "解像度が高い順", "解像度が低い順"];
const soundNames = [
  "ころんと弾む",
  "決定音・木琴",
  "ページをめくる",
  "小さなクリック",
  "窓辺のワルツ",
  "きらめき",
  "遠くの波音",
  "ぽちゃん",
  "スイッチ",
  "波打ち際",
  "コトン",
  "風の通り道",
  "カチッ",
  "雨あがりの街",
  "ガラスの粒",
  "足音・砂浜",
  "夕暮れのカフェ",
  "朝の支度",
  "余韻",
  "水平線",
  "鳥のさえずり",
  "タイプ音",
];
const works = [
  "海辺の散歩",
  "港町と白い灯台",
  "夕暮れの岬",
  "船の旅・短編",
  "風と波音",
  "あの日の海",
  "島の日記",
  "夏の終わり",
  "朝の船着場",
];
const assets = [
  "海と入道雲",
  "波打ち際",
  "遠くのヨット",
  "岬の月",
  "水平線",
  "夕日と砂浜",
  "灯台と雲",
  "風のある日",
  "小さな港",
  "海岸線",
  "海辺の朝",
  "黄昏",
  "浜辺の光",
];
const data = [
  [
    0.74, 0.42, 1.3, 0.12, 83, 0.88, 9.28, 0.29, 0.18, 5, 0.63, 121, 0.24, 157, 0.48, 2.3, 182, 72, 49, 614,
    14.6, 1,
  ],
  [8, 3, 21, 5.8, 10, 30, 1.4, 4.3, 15, 12, 6, 4, 25],
  [8, 12, 19, 6, 14, 3, 9, 7, 11, 15, 22, 4, 5, 8, 26, 2, 13, 32, 10, 3, 11, 21, 16, 5, 9, 7, null],
  [59, 132, 47, 15, 183, 113, 54, 29, 340],
].map((durations, mode) =>
  durations.map((seconds, id) => {
    let res = [0, 2, 0, 0, 0, 2, 2, 3, 2, 1, 4, 1, 4, 2, 3, 3, 0, 2, 2, 1, 2, 0, 4, 4, 0, 2, 5][id],
      fav = [1, 5, 7, 12, 14, 21, 23].includes(id);
    let day = ["7月23日", "7月20日", "5月22日"][Math.floor(id / 9)];
    let name = [soundNames[id], assets[id], `C${String(452 - id).padStart(4, "0")}.MP4`, works[id]][mode];
    return {
      id,
      seconds,
      res,
      fav,
      name,
      day,
      tag: mode === 0 ? (seconds >= 40 ? "BGM" : "SE") : id % 2 ? "灯台" : "海辺",
    };
  }),
);
const attrs = { lo: "", hi: "", sizes: [], sort: 0, star: false, term: "", day: "", audio: "" };
let searches = [
  { mode: 0, title: "一瞬の効果音", hi: "0.5", sort: 1, audio: "SE" },
  { mode: 0, title: "1〜3分のBGM", lo: "1:00", hi: "3:00", sort: 1, audio: "BGM" },
  { mode: 1, title: "5秒未満の動画", hi: "5", sort: 1 },
  { mode: 2, title: "短い横向きの4K", hi: "15", sizes: [0], sort: 1 },
  { mode: 2, title: "縦動画の候補", sizes: [1, 3], sort: 3 },
  { mode: 3, title: "1分未満の作品", hi: "60", sort: 2 },
];
let pages = [
  { hi: "1", sort: 1 },
  { hi: "10", sort: 2 },
  { hi: "15", sizes: [0, 2], sort: 3 },
  { hi: "60", sort: 2 },
].map((p) => ({ ...attrs, ...p }));
const hash = location.hash;
let mode = hash.includes("footage") ? 2 : hash.includes("video") ? 1 : hash.includes("works") ? 3 : 0;
let q = pages[mode],
  visible = [],
  picked = null,
  strip = false,
  mini = hash.includes("mini") || innerWidth < 600,
  panel = !mini,
  light = hash.includes("light");
if (hash.includes("portrait")) q.sizes = [1, 3];
let $app = $(".app");
const unit = () => (mode === 0 ? "件" : "本");
const fmt = (n) =>
  n === null
    ? "不明"
    : n < 1
      ? n + " 秒"
      : n % 1
        ? n + " 秒"
        : Math.floor(n / 60) + ":" + String(n % 60).padStart(2, "0");
const human = (n) => (n >= 60 && n % 60 === 0 ? n / 60 + "分" : n + "秒");
const num = (s) => {
  let t = s.trim().normalize("NFKC");
  if (!t) return null;
  if (!/^(?:\d+:)?(?:\d+\.?\d*|\.\d+)$/.test(t)) return NaN;
  let a = t.split(":").map(Number);
  let x = a.length === 1 ? a[0] : a[1] >= 60 ? NaN : a[0] * 60 + a[1];
  return Number.isFinite(x) ? x : NaN;
};
const invalid = (p) =>
  Number.isNaN(num(p.lo)) || Number.isNaN(num(p.hi))
    ? "秒数か「分:秒」で入力してください"
    : num(p.hi) !== null && (num(p.lo) || 0) >= num(p.hi)
      ? "上限は下限より大きくしてください"
      : "";
function match(p, m = mode) {
  let l = num(p.lo),
    h = num(p.hi),
    keywords = p.term
      .trim()
      .toLowerCase()
      .normalize("NFKC")
      .replace(/(\d)\s*[x×]\s*(?=\d)/g, "$1x")
      .split(/\s+/);
  return data[m]
    .filter((a) => {
      if ((p.star && !a.fav) || (p.day && p.day !== a.day) || (p.audio && p.audio !== a.tag)) return false;
      if (
        (l !== null && (a.seconds === null || a.seconds < l)) ||
        (h !== null && (a.seconds === null || a.seconds >= h))
      )
        return false;
      if (m === 2 && p.sizes.length && !p.sizes.includes(a.res)) return false;
      const hay = (
        a.name +
        " " +
        a.tag +
        (m === 2
          ? " " +
            sizes[a.res].replaceAll(" ", "").replace("×", "x") +
            " " +
            ["4K", "4K", "フルHD FHD", "フルHD FHD", "HD", "解像度不明"][a.res] +
            " " +
            a.day
          : "")
      )
        .toLowerCase()
        .normalize("NFKC");
      return keywords.every((term) => hay.includes(term.replace("×", "x")));
    })
    .sort((a, b) => {
      if (!p.sort) return 0;
      let get = (x) => (p.sort <= 2 ? x.seconds : pixels[x.res]);
      let x = get(a),
        y = get(b);
      return x == null || y == null
        ? (x == null) - (y == null)
        : p.sort === 1 || p.sort === 4
          ? x - y
          : y - x;
    });
}
const sideRow = (id, ic, s, n, on = false, cl = "") =>
  `<button class="${cl} ${on ? "active" : ""}" data-side="${id}">${icon(ic)}<span>${safe(s)}</span><small>${n}</small></button>`;
function sidebar() {
  let a = data[mode],
    s =
      "<h3>ライブラリ</h3>" +
      sideRow(
        "all",
        mode === 0 ? "wave" : mode === 2 ? "clip" : "film",
        "すべての" + names[mode],
        a.length,
        !q.star && !q.audio && !q.day,
      ) +
      sideRow("star", "star", "お気に入り", a.filter((x) => x.fav).length, q.star, "star");
  if (mode <= 1)
    s =
      "<h3>素材の種類</h3>" +
      [0, 1]
        .map((m) => sideRow("m" + m, ["music", "clip"][m], names[m], data[m].length, mode === m))
        .join("") +
      sideRow("star", "star", "お気に入り", a.filter((x) => x.fav).length, q.star, "star");
  if (mode === 2)
    s +=
      "<h3>撮影日</h3>" +
      ["7月23日", "7月20日", "5月22日"]
        .map((d) => sideRow(d, "calendar", d, a.filter((x) => x.day === d).length, q.day === d))
        .join("");
  s +=
    "<h3>保存した検索</h3>" +
    searches
      .map((o, i) =>
        o.mode === mode || (o.mode < 2 && mode < 2)
          ? sideRow("s" + i, "save", o.title, match({ ...attrs, ...o }, o.mode).length, false, "saved")
          : "",
      )
      .join("");
  $("#side").innerHTML = s;
}
const starBtn = (a) =>
  `<button class="fav ${a.fav ? "marked" : ""}" data-fav="${a.id}" aria-label="${a.name}のお気に入り" aria-pressed="${a.fav}">${icon("star")}</button>`;
function row(a) {
  let start = `data-id="${a.id}" class="${picked === a.id ? "picked " : ""}`;
  if (mode === 0)
    return `<div ${start}sound"><div class="item"><span class="badge ${a.tag === "SE" ? "" : "music"}">${icon(a.tag === "SE" ? "wave" : "music")}</span><div><b>${a.name}</b><small>${a.tag}　·　${a.tag === "SE" ? "WAV" : "MP3"}</small></div></div>${wave(a.id, a.tag === "BGM")}<time>${fmt(a.seconds)}</time>${starBtn(a)}</div>`;
  let v = mode === 2 && [1, 3].includes(a.res),
    size =
      mode === 2
        ? `<small>${a.res === 5 ? "解像度 " : `<i class="shape ${v ? "vert" : ""}"></i>`}${sizes[a.res]}</small>`
        : "";
  let ill =
    a.seconds === null
      ? ""
      : Array.from({ length: strip && mode === 2 ? 4 : 1 }, (_, i) =>
          art(a.id + mode - 2 + (mode === 1 ? 7 : 0), i),
        ).join("");
  return `<div ${start}media ${strip && mode === 2 ? "strip" : ""}"><div class="poster ${v ? "vert" : ""}">${ill}<time>${fmt(a.seconds)}</time>${starBtn(a)}</div><div class="caption"><div class="meta"><b>${a.name}</b><small>${mode === 2 ? a.day : ""}</small></div>${size}</div></div>`;
}
function results() {
  const el = $("#results");
  visible = match(q);
  let n = visible.length;
  if (!visible.some((a) => a.id === picked))
    picked = visible[mode === 0 && picked === null ? 2 : 0]?.id ?? visible[0]?.id ?? null;
  $("#count").textContent = invalid(q) ? "" : n + " " + unit();
  $("#state").textContent = picked == null ? "選択なし" : `1 ${unit()}を選択`;
  $("#done").textContent = n + unit() + "を表示";
  $("#save").disabled = $("#done").disabled = !!invalid(q);
  let html = "";
  if (invalid(q) || !n)
    html = `<div class="empty">${icon("search")}${invalid(q) || "条件に合う" + names[mode] + "がありません"}<button data-erase="all">絞り込みを解除</button></div>`;
  else if (mode === 0)
    html =
      `<div class="audiohead"><span>ファイル名</span><span>波形</span><button data-order="${q.sort === 1 ? 2 : 1}">長さ ${["↕", "↑", "↓"][q.sort]}</button></div>` +
      visible.map(row).join("");
  else {
    const group = (a) =>
      `<div class="${strip && mode === 2 ? "strips" : "tiles"}">${a.map(row).join("")}</div>`;
    if (mode === 2 && !q.sort)
      html = [...new Set(visible.map((a) => a.day))]
        .map(
          (day) =>
            `<h2 class="day">${icon("calendar")}${day}</h2>` + group(visible.filter((a) => a.day === day)),
        )
        .join("");
    else html = group(visible);
  }
  el.innerHTML = html;
}
function chips() {
  let s = "",
    l = num(q.lo),
    h = num(q.hi);
  const chip = (id, ic, t) =>
    `<span class="tag">${icon(ic)}${t}<button data-erase="${id}" aria-label="${t}を解除">${icon("x")}</button></span>`;
  if (q.audio) s += chip("audio", "music", q.audio);
  if (q.day) s += chip("day", "calendar", q.day);
  if (q.star) s += chip("star", "star", "お気に入り");
  if (!invalid(q) && (l !== null || h !== null))
    s += chip(
      "length",
      "time",
      [l !== null ? human(l) + "以上" : "", h !== null ? human(h) + "未満" : ""].filter(Boolean).join(" ・ "),
    );
  for (let i of q.sizes) s += chip(i, "screen", sizes[i]);
  $("#chips").innerHTML = s;
}

const presets = () =>
  mode === 0
    ? [
        ["", "0.5", "0.5秒未満"],
        ["", "1", "1秒未満"],
        ["", "3", "3秒未満"],
        ["1:00", "3:00", "1〜3分"],
      ]
    : [
        ["", "5", "5秒未満"],
        ["", "15", "15秒未満"],
        ["", "30", "30秒未満"],
        ["", "60", "1分未満"],
      ];
function refresh(reset = true) {
  if (reset) $("#results").scrollTop = 0;
  $("#popup").hidden = true;
  $app.classList.toggle("mini", mini);
  document.documentElement.dataset.theme = light ? "dawn" : "main";
  $("#theme").innerHTML = icon(light ? "moon" : "sun");
  $("#mini").innerHTML = icon(mini ? "expand" : "min");
  $("#panel").hidden = !panel;
  $("#filters").classList.toggle("on", panel);
  $("#starOnly").classList.toggle("marked", q.star);
  $("#tabs").innerHTML = ["素材", "撮影映像", "作品"]
    .map(
      (title, i) =>
        `<button data-mode="${[0, 2, 3][i]}" class="${(mode === 0 ? 0 : mode - 1) === i ? "on" : ""}">${icon(["stack", "film", "work"][i])}${title}</button>`,
    )
    .join("");
  $("#heading").textContent = names[mode];
  $("#sort").innerHTML = icon("sort") + order[q.sort] + icon("chev");
  $("#formats").innerHTML =
    mode === 2
      ? ["グリッド", "フィルムストリップ"]
          .map(
            (s, i) =>
              `<button class="${strip === !!i ? "on" : ""}" title="${s}" aria-label="${s}" data-format="${i}">${icon(i ? "frames" : "grid")}</button>`,
          )
          .join("")
      : "";
  for (const key of ["term", "lo", "hi"]) if ($("#" + key).value !== q[key]) $("#" + key).value = q[key];
  $("#help").textContent = invalid(q) || "秒（0.5）または分:秒（1:30）で入力";
  $("#help").className = invalid(q) ? "err" : "";
  $("#clearTime").disabled = !q.lo && !q.hi;
  $("#quick").innerHTML = presets()
    .map(
      ([l, h, t], i) =>
        `<button data-range="${i}" class="${num(q.lo) === num(l) && num(q.hi) === num(h) ? "on" : ""}">${t}</button>`,
    )
    .join("");
  let extra = "";
  if (mode === 2) {
    extra =
      `<h2>${icon("screen")}解像度<button class="resetOne" data-erase="res" ${q.sizes.length ? "" : "disabled"}>解除</button></h2>` +
      sizes
        .map((s, i) => {
          let on = q.sizes.includes(i),
            n = match({ ...q, sizes: [i] }).length;
          return `<button class="res ${on ? "on" : ""}" role="checkbox" aria-checked="${on}" data-res="${i}"><span class="box">${on ? icon("check") : ""}</span>${i === 5 ? "" : `<i class="shape ${[1, 3].includes(i) ? "vert" : ""}"></i>`}<strong>${s}</strong><span>${["4K", "4K", "フルHD", "フルHD", "HD", ""][i]}</span><small>${n}本</small></button>`;
        })
        .join("");
  }
  if (mode === 0)
    extra = `<h2>${icon("tag")}タグ</h2><div class="toggle">${["", "SE", "BGM"].map((t) => `<button class="${q.audio === t ? "on" : ""}" data-audio="${t}">${t || "すべて"}</button>`).join("")}</div>`;
  $("#extra").innerHTML = extra;
  $("#ordering").classList.toggle("orderGrid", mode === 2);
  $("#ordering").innerHTML =
    `<h2>${icon("sort")}並べ替え</h2>` +
    order
      .slice(0, mode === 2 ? 5 : 3)
      .map(
        (t, i) =>
          `<button data-order="${i}" class="${q.sort === i ? "on" : ""}"><i class="radio"></i>${t}</button>`,
      )
      .join("");
  sidebar();
  chips();
  results();
}
function change(m, v) {
  mode = +m;
  if (v) pages[mode] = { ...attrs, ...v, sizes: [...(v.sizes || [])] };
  q = pages[mode];
  picked = null;
  $("#fields").scrollTop = 0;
}
function clearOne(k) {
  if (k === "length") q.lo = q.hi = "";
  else if (k === "all") change(mode, { sort: q.sort });
  else if (k === "res") q.sizes = [];
  else if (/^\d+$/.test(k)) q.sizes = q.sizes.filter((i) => i !== +k);
  else q[k] = attrs[k];
}
function menu(anchor, content) {
  const p = $("#popup"),
    r = anchor.getBoundingClientRect(),
    a = $app.getBoundingClientRect();
  if (!p.hidden && p.dataset.from === anchor.id) {
    p.hidden = true;
    return;
  }
  p.dataset.from = anchor.id;
  p.innerHTML = content;
  p.hidden = false;
  p.style.left =
    Math.max(
      6,
      Math.min(r.x - a.x - (anchor.id === "sort" ? p.offsetWidth - r.width : 0), a.width - p.offsetWidth - 7),
    ) + "px";
  p.style.top = r.bottom - a.y + 4 + "px";
}
function flipMini() {
  mini = !mini;
  panel = !mini;
}
function onSide(k) {
  if (k === "all") change(mode, {});
  else if (k === "star") q.star = !q.star;
  else if (k[0] === "m") change(k.slice(1));
  else if (k[0] === "s") {
    const { title, mode: m, ...v } = searches[+k.slice(1)];
    change(m, v);
  } else q.day = q.day === k ? "" : k;
}
const dlg = $("dialog");
function store() {
  const title = $("#title").value.trim();
  if (!title) return;
  searches.unshift({ ...q, mode, title, sizes: [...q.sizes] });
  dlg.close();
  panel = false;
  refresh(false);
}
function startSave() {
  $("#title").value = "";
  $("#store").disabled = true;
  dlg.showModal();
  $("#title").focus();
}
$("#title").oninput = () => ($("#store").disabled = !$("#title").value.trim());
$("#title").onkeydown = (e) => {
  if (e.key === "Enter" && !e.isComposing) store();
};
for (const k of ["lo", "hi", "term"])
  $("#" + k).oninput = (e) => {
    q[k] = e.target.value;
    refresh();
  };
document.addEventListener("click", (e) => {
  const b = e.target.closest("button");
  let keep = false;
  if (!b) {
    $("#popup").hidden = true;
    const row = e.target.closest("[data-id]");
    if (row) {
      picked = +row.dataset.id;
      results();
      $("#results").focus({ preventScroll: true });
    }
    return;
  }
  if (b.id !== "sort" && b.id !== "kind") $("#popup").hidden = true;
  let d = b.dataset;
  if ("mode" in d) {
    if (!(d.mode === "0" && mode <= 1)) change(d.mode);
  } else if ("range" in d) [q.lo, q.hi] = presets()[+d.range];
  else if ("res" in d) {
    let i = +d.res;
    q.sizes = q.sizes.includes(i) ? q.sizes.filter((v) => v !== i) : [...q.sizes, i];
  } else if ("audio" in d) q.audio = d.audio;
  else if ("side" in d) {
    onSide(d.side);
    if ($app.clientWidth <= 805) panel = false;
  } else if ("format" in d) strip = !!+d.format;
  else if ("erase" in d) clearOne(d.erase);
  else if ("order" in d) q.sort = +d.order;
  else if ("fav" in d) {
    let a = data[mode][+d.fav];
    a.fav = !a.fav;
    keep = true;
  } else
    switch (b.id) {
      case "sort":
        return menu(
          b,
          order
            .slice(0, mode === 2 ? 5 : 3)
            .map(
              (s, i) =>
                `<button data-order="${i}" class="${i === q.sort ? "active" : ""}">${icon(i === q.sort ? "check" : i >= 3 ? "screen" : i === 0 ? "list" : "time")}${s}</button>`,
            )
            .join(""),
        );
      case "kind":
        return menu(
          b,
          names
            .map((t, i) =>
              sideRow("m" + i, ["music", "clip", "film", "work"][i], t, data[i].length, mode === i),
            )
            .join("") +
            "<hr><h3>保存した検索</h3>" +
            searches
              .map((o, i) => sideRow("s" + i, "save", o.title, match({ ...attrs, ...o }, o.mode).length))
              .join(""),
        );
      case "theme":
        light = !light;
        keep = true;
        break;
      case "mini":
        flipMini();
        keep = true;
        break;
      case "starOnly":
        q.star = !q.star;
        break;
      case "filters":
        panel = !panel;
        keep = true;
        break;
      case "done":
      case "close":
        panel = false;
        keep = true;
        break;
      case "clear":
        change(mode, {});
        break;
      case "clearTime":
        clearOne("length");
        break;
      case "save":
        return startSave();
      case "store":
        return store();
      case "cancel":
        return dlg.close();
      case "reset":
        return location.reload();
      default:
        return;
    }
  refresh(!keep);
  if ((b.id === "close" || b.id === "done") && picked !== null) $("#results").focus({ preventScroll: true });
});
document.addEventListener("keydown", (e) => {
  if (e.isComposing || dlg.open) return;
  let cmd = e.metaKey || e.ctrlKey,
    key = e.key.toLowerCase();
  if (cmd && key === "f") {
    e.preventDefault();
    if ($app.clientWidth <= 805) panel = false;
    refresh(false);
    $("#term").select();
    return;
  }
  if (cmd && e.shiftKey && (key === "s" || key === "m")) {
    e.preventDefault();
    if (key === "m") flipMini();
    else panel = !panel;
    refresh(false);
    if (panel) $("#lo").focus();
    return;
  }
  if (e.key === "Escape") {
    if (!$("#popup").hidden) $("#popup").hidden = true;
    else if (e.target.tagName === "INPUT") e.target.blur();
    else {
      panel = false;
      refresh(false);
    }
    return;
  }
  if (e.target.tagName === "INPUT" || cmd || !visible.length) return;
  if (key === "s") {
    let a = data[mode][picked];
    a.fav = !a.fav;
    refresh(false);
    return;
  }
  if (!["arrowdown", "arrowup", "arrowleft", "arrowright"].includes(key)) return;
  e.preventDefault();
  let i = visible.findIndex((x) => x.id === picked);
  let cols = $(".tiles") ? getComputedStyle($(".tiles")).gridTemplateColumns.split(" ").length : 1;
  let j = i + { arrowdown: cols, arrowup: -cols, arrowleft: -1, arrowright: 1 }[key];
  picked = visible[Math.min(visible.length - 1, Math.max(0, j))].id;
  results();
  $(".picked")?.scrollIntoView({ block: "nearest" });
});
refresh();
