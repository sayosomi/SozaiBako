"use strict";

// この見本では実ファイルや台帳に触れず、ページ内のサンプルだけを変更する。
const $ = (selector) => document.querySelector(selector);
const icons = {
  more: "M5 12h.1m6.9 0h.1m6.9 0h.1",
  pen: "M4 16 16 4l4 4L8 20l-5 1zM13 7l4 4",
  open: "M13 4h7v7M20 4 10 14m0-9H4v15h15v-6",
  box: "M3 7l9-5 9 5v10l-9 5-9-5zM3 7l9 5 9-5m-9 5v10M7.5 4.5l9 5v4",
  stack: "M2 7l10-5 10 5-10 5zM2 12l10 5 10-5M2 17l10 5 10-5",
  camera: "M3 5h12v14H3zM15 10l6-4v12l-6-4",
  film: "M3 4h18v16H3zM3 8h18M3 16h18M8 4v4m8-4v4M8 16v4m8-4v4",
  reset: "M3 11a9 9 0 1 1 2 7M3 4v7h7", undo: "M9 4l-6 6 6 6M3 10h11a6 6 0 0 1 6 6v4",
  moon: "M21 14A9.5 9.5 0 0 1 10 3a9 9 0 0 0 11 11z",
  sun: "M17 12a5 5 0 1 1-10 0 5 5 0 1 1 10 0M12 2v2m0 16v2M2 12h2m16 0h2M5 5l1 1m12 12 1 1M5 19l1-1M18 6l1-1",
  mini: "M4 10h6V4m4 16v-6h6M3 3l7 7m4 4 7 7", expand: "M4 10V4h6m4 16h6v-6M4 4l6 6m4 4 6 6",
  plus: "M5 12h14M12 5v14", close: "M6 6l12 12M6 18 18 6", check: "M3 3h18v18H3zM7 12l3 3 7-7",
  search: "M18 10.5a7.5 7.5 0 1 1-15 0 7.5 7.5 0 1 1 15 0M16 16l5 5",
  filter: "M3 7h5m4 0h9M3 17h10m4 0h4M8 4v6m9 4v6",
  info: "M21.5 12a9.5 9.5 0 1 1-19 0 9.5 9.5 0 1 1 19 0M12 11v5m0-9v.2",
  help: "M21.5 12a9.5 9.5 0 1 1-19 0 9.5 9.5 0 1 1 19 0M9 9a3 3 0 1 1 4 3c-1 .4-1 1-1 2m0 3v.2",
  star: "M12 2l3 6.5 7 1-5 5 1.2 7L12 18l-6.2 3.5 1.2-7-5-5 7-1z",
  audio: "M2 10v4m4-8v12m4-15v18m4-14v10m4-12v14m4-10v6",
  text: "M4 7V4h16v3M12 4v16m-4 0h8", sheet: "M5 2h9l5 5v15H5zM14 2v6h5M9 12h6m-6 4h4",
  copy: "M8 8h12v13H8zM4 16V3h12", next: "M9 5l7 7-7 7",
  pair: "M10 14l4-4m-2-3 2-2a4 4 0 0 1 6 6l-3 3M7 10l-3 3a4 4 0 0 0 6 6l2-2",
  single: "M5 3h14v18H5zM9 8h6", warn: "M12 3 1.5 21h21zM12 10v4m0 3v.3",
  trash: "M3 6h18M9 6V3h6v3M6 6l1 15h10l1-15m-8 4v7m4-7v7",
  drag: "M4 4l6 17 2-8 8-2zM14 14l6 6", play: "M8 5l11 7-11 7z", pause: "M8 5h2v14H8zm6 0h2v14h-2z",
  folder: "M2 5h8l2 3h10v12H2z", ok: "M4 12l5 5L20 6",
};
const icon = (key) => `<svg class="icon ${key}" aria-hidden="true" viewBox="0 0 24 24"><path d="${icons[key]}"/></svg>`;
document.querySelectorAll("[data-icon]").forEach((el) => el.outerHTML = icon(el.dataset.icon));

const types = {
  audio: ["音声", "audio", "ファイル名・セリフを検索", "TXT", "LAB"],
  footage: ["撮影映像", "camera", "クリップ名・XML を検索", "XML"],
  works: ["作品", "film", "作品名・完成動画・DRT を検索", "DRT"],
};
const roles = { TXT: "セリフ", LAB: "口パク", XML: "撮影情報", DRT: "完成版タイムライン", PNG: "サムネイル", SRT: "字幕" };
const ext = (file) => file.split(".").pop().toUpperCase();
function version(name, file, duration, files, frame, review = false) {
  return { name, file, duration, frame, review, removed: false,
    parts: files.map((file) => ({ file, linked: !review })) };
}
function audio(id, speech, files, duration, used = "") {
  const stem = "ナレーション_" + String(id).padStart(3, "0");
  const parts = files.map((type) => stem + "." + type);
  return { id, speech, used, star: id === 2 || id === 5, versions: [
    version("音声", stem + ".wav", duration, parts, id)
  ] };
}
function clip(id, files, frame, review = false) {
  return { id, versions: [version("撮影映像", id + ".MP4", "0:" + (12 + frame), files, frame, review)] };
}
function work(id, title, versions, extras = []) {
  return { id, title, versions, extras };
}
function samples() {
  const both = ["txt", "lab"];
  return {
    audio: [
      audio(1, "朝の港に、最初の船がやってきました。\n今日はこの船で、灯台の島へ向かいます。", both, "0:07", "灯台のある島へ"),
      audio(2, "潮風が、少し冷たく感じます。", both, "0:03"),
      audio(3, "向こうに見えるのが、白い灯台です。", ["txt"], "0:04"),
      audio(4, "海の色が変わってきたね。", both, "0:03"),
      audio(5, "ここからは歩いて行きましょう。", ["txt"], "0:03", "海辺を歩く"),
      audio(6, "", ["lab"], "0:02"),
      audio(7, "", [], "0:05"),
      audio(8, "最後まで、ご覧いただきありがとうございました。", both, "0:04"),
    ],
    footage: [
      clip("A001", ["A001M01.XML"], 2),
      clip("A002", ["A002.XML"], 1),
      clip("A003", ["A003.XML", "A003M01.XML"], 3, true),
      clip("A004", [], 4),
      clip("A005", ["A005M01.XML"], 5),
      clip("A006", ["A006M01.XML"], 6),
    ],
    works: [
      work("island", "灯台のある島へ", [
        version("本編", "灯台のある島へ_本編.mov", "4:32", ["灯台のある島へ_本編.drt"], 2),
        version("ショート版", "灯台のある島へ_短編.mp4", "0:48", ["灯台のある島へ_短編.drt"], 9),
      ], ["灯台のある島へ.png", "灯台のある島へ.srt"]),
      work("walk", "海辺を歩く", [version("完成版", "海辺を歩く.mp4", "3:25", ["海辺を歩く.drt"], 4, true)]),
      work("port", "夕凪の港", [version("完成版", "夕凪の港.mov", "1:37", [], 3)]),
      work("horizon", "水平線の向こう", [version("完成版", "水平線の向こう.mp4", "6:12", ["水平線の向こう.drt"], 0)]),
      work("night", "夜を待つ", [version("完成版", "夜を待つ.mp4", "2:24", ["夜を待つ.drt"], 5)]),
      work("dawn", "日の出の航路", [version("完成版", "日の出の航路.mp4", "3:10", ["日の出の航路.drt"], 6)]),
    ],
  };
}
const app = $("#app"), modal = $("dialog"), input = $("#q");
let data = samples(), tab, filter, visible, selected, multi, anchor, undo, timer;
const current = (item) => item.active || item.versions.find((v) => !v.removed);
const live = (item) => item.versions.filter((v) => !v.removed);
const linked = (v) => v.parts.filter((p) => p.linked).map((p) => p.file);
const has = (v, type) => linked(v).some((name) => ext(name) === type);
const textOf = (item) => has(current(item), "TXT") ? item.speech : "";
const titleOf = (item) => item.displayName || item.title || current(item).file;
function escapeText(value) {
  const span = document.createElement("span");
  span.textContent = value;
  return span.innerHTML;
}
const withParts = (v) => [v.file, ...linked(v)];
const badge = (type, label = type) => `<span class="badge ${type}">${label}</span>`;
const badges = (v) => v.review ? badge("warning", "要確認") :
  linked(v).map((f) => badge(ext(f))).join("") || (tab === "works" ? badge("plain", "動画のみ") : "");
function notice(message) {
  clearTimeout(timer);
  $("#toast").textContent = message;
  $("#toast").hidden = false;
  timer = setTimeout(() => $("#toast").hidden = true, 2900);
}
function changeTab() {
  hideMenu();
  tab = Object.hasOwn(types, location.hash.slice(1)) ? location.hash.slice(1) : "audio";
  document.querySelectorAll("nav a").forEach((a) => a.setAttribute("aria-current", a.hash === "#" + tab ? "page" : "false"));
  filter = "all";
  input.value = "";
  input.placeholder = types[tab][2];
  multi = false;
  selected = [];
  anchor = null;
  closeDetail();
  modal.close();
  render();
  $("#list").scrollTop = 0;
}
function matches(item) {
  const v = current(item);
  const normalize = (s) => s.normalize("NFKC").toLowerCase();
  const speech = normalize(textOf(item));
  const fields = normalize([titleOf(item), item.memo, ...withParts(v), speech].join(" "));
  return normalize(input.value).trim().split(/\s+/).every((part) => {
    const word = part.replace(/^-/, "");
    let found = fields.includes(word);
    if (word.startsWith("speech:")) found = !!speech && speech.includes(word.slice(7));
    if (word.startsWith("has:")) found = has(v, word.slice(4).toUpperCase());
    return part.startsWith("-") ? !found : found;
  });
}
function options() {
  const [title, symbol, , ...formats] = types[tab];
  const rows = [
    ["all", title, symbol, () => true],
    ["star", "お気に入り", "star", (i) => i.star],
    ...formats.map((key) => [key, key + " あり", key === "TXT" ? "text" : "pair", (i) => has(current(i), key)]),
    ["none", tab === "works" ? "動画のみ" : "付属なし", "single", (i) => !current(i).review && !linked(current(i)).length],
  ];
  if (tab !== "audio") rows.push(["review", "要確認", "warn", (i) => current(i).review]);
  return rows;
}
function filterButtons(items) {
  return options().map(([id, label, symbol, test], n) => `
    ${n === 0 ? "<h3>ライブラリ</h3>" : n === 2 ? "<h3>付属ファイル</h3>" : ""}
    <button data-act="filterBy" data-key="${id}" aria-pressed="${id === filter}">
      ${icon(symbol)}${label}<small>${items.filter(test).length}</small>
    </button>`).join("");
}
function render() {
  const items = data[tab].filter((i) => live(i).length);
  const [, label, , test] = options().find(([id]) => id === filter);
  visible = items.filter((i) => test(i) && matches(i));
  selected = visible.filter((i) => selected.includes(i));
  if (!selected.length && !multi && visible.length) selected = [visible[0]];
  $("#filters").innerHTML = filterButtons(items);
  $("h1").textContent = label;
  $("#count").textContent = visible.length + " 件";
  $('[data-act="restore"]').disabled = !undo;
  $('[data-act="import"]').hidden = tab !== "audio";
  $('[data-act="multi"]').setAttribute("aria-pressed", String(multi));
  $('[data-act="theme"]').innerHTML = icon(document.documentElement.dataset.theme === "main" ? "sun" : "moon");
  $('[data-act="compact"]').innerHTML = icon(app.classList.contains("compact") ? "expand" : "mini");
  renderList();
  renderDetail();
}
function playButton(n) {
  return `<button class="player" data-act="play" data-n="${n}" title="再生・一時停止" aria-label="再生・一時停止">${icon("play")}</button>`;
}
function renderList() {
  stopPreview();
  const list = $("#list");
  list.className = tab;
  list.innerHTML = visible.map((item, n) => {
    const v = current(item);
    const selectedMark = selected.includes(item);
    const favorite = `<button class="favorite" data-act="star" data-n="${n}" aria-pressed="${!!item.star}" aria-label="お気に入り">${icon("star")}</button>`;
    const tick = multi ? `<span class="tick">${selectedMark ? icon("ok") : ""}</span>` : "";
    const select = `data-act="select" data-n="${n}" aria-pressed="${selectedMark}"`;
    const title = escapeText(titleOf(item));
    if (tab === "audio") return `<article class="row ${selectedMark ? "chosen" : ""}">
      ${playButton(n)}
      <button ${select} class="pick">
        <span class="fileline">${tick}<b>${title}</b>${badges(v)}</span>
        ${textOf(item) ? `<span class="excerpt">${textOf(item).split("\n")[0]}</span>` : ""}
        <span class="track">${wave(v.frame + 9, false)}<time>${v.duration}</time></span>
      </button>${favorite}</article>`;
    return `<article class="tile ${selectedMark ? "chosen" : ""}">
      <button ${select} class="pick">
        <span class="picture">${art(v.frame, 0, "list" + n)}
          ${tick}<time>${v.duration}</time>
          ${item.title ? `<span class="cover">${item.title}</span>` : ""}
        </span>
        <b>${title}</b>
        <span class="fileline">${badges(v)}${tab === "works" ? v.name + (live(item).length > 1 ? " ・ " + live(item).length + " 版" : "") : "4K ・ 30 fps"}</span>
      </button>${favorite}</article>`;
  }).join("") || `<div class="empty">${icon("search")}該当する項目がありません<button data-act="clear">絞り込みを解除</button></div>`;
  renderHandles();
}

function fileRow(file, index, role) {
  const type = ext(file);
  const body = `<span class="doc ${type}">${icon(roles[type] ? "sheet" : types[tab][1])}</span>
    <span><b>${file}</b><small>${role || roles[type] || (tab === "works" ? "完成動画" : "本体")}</small></span>`;
  return index === undefined ? `<div class="file">${body}</div>` :
    `<button class="file" data-act="one" data-n="${index}" title="このファイルだけを渡す">${body}${icon("drag")}</button>`;
}
function renderDetail() {
  const item = selected[0];
  const group = selected.length > 1;
  const header = `<div class="detailTop"><h2>${group ? "選択した項目" : "詳細"}</h2>
    <button data-act="back" aria-label="詳細を閉じる">${icon("close")}</button></div>`;
  if (!item) {
    $("#detail").innerHTML = header + '<p class="empty">項目を選んでください</p>';
    $("#actions").innerHTML = "";
    return;
  }
  $("#actions").innerHTML = `<button class="primary" data-act="transfer">${icon("drag")}ドラッグの内容を確認</button>
    <button class="danger" data-act="trash">${icon("trash")}ゴミ箱に入れる…</button>`;
  if (group) {
    $("#detail").innerHTML = header + `<h2>${selected.length} 件を選択中</h2>` + selected.map((i) =>
      `<button class="remove" data-act="remove" data-n="${visible.indexOf(i)}">${current(i).file} ${badges(current(i))}${icon("close")}</button>`).join("");
    return;
  }
  const v = current(item);
  const names = withParts(v);
  const versions = tab === "works" && live(item).length > 1 ?
    `<div class="segments">${live(item).map((ver, n) =>
      `<button data-act="version" data-n="${n}" aria-pressed="${v === ver}">${ver.name}</button>`).join("")}</div>` : "";
  const description = tab === "audio" ? `<div class="sound"><span>${icon("audio")}</span>
    <div><b>${escapeText(titleOf(item))}</b><small>WAV　・　48 kHz　・　${v.duration}</small></div></div>` :
    `<div class="picture">${art(v.frame, 1, "detail")}<time>${v.duration}</time></div>
     <h2>${escapeText(titleOf(item))}</h2>${versions}`;
  const quote = textOf(item) ? `<div class="quote">
    <h3>セリフ<button data-act="copy">${icon("copy")}セリフをコピー</button></h3>
    <p>${textOf(item)}</p></div>` : "";
  $("#detail").innerHTML = header + description +
    (item.memo ? `<p class="memo">${escapeText(item.memo)}</p>` : "") + quote +
    `<div class="sectionTitle"><h3>${tab === "works" ? "この版のファイル" : "本体と付属ファイル"}<small>${names.length}</small></h3>
      ${v.parts.length ? '<button data-act="edit">関連を編集</button>' : ""}</div>
      ${v.review ? `<button class="warning review" data-act="edit">${icon("warn")}組み合わせを要確認${icon("next")}</button>` : ""}
      <div class="files">${names.map((f, i) => fileRow(f, i)).join("")}</div>
      ${item.used ? `<h3>使用作品</h3><button class="used" data-act="used">${art(item.id === 1 ? 2 : 4, 0, "used")}${item.used}${icon("next")}</button>` : ""}
      ${item.extras?.length ? `<h3>作品共通</h3><small>${item.extras.join("　")}</small>` : ""}`;
  $("#detail").scrollTop = 0;
}
function closeDetail() { app.classList.remove("show-detail"); }
function select(n, event) {
  const target = visible[n];
  if (event.shiftKey && visible.includes(anchor)) {
    const from = visible.indexOf(anchor);
    selected = visible.slice(Math.min(from, n), Math.max(from, n) + 1);
  } else if (multi || event.metaKey || event.ctrlKey) {
    selected = visible.filter((i) => i === target ? !selected.includes(i) : selected.includes(i));
    anchor = target;
  } else {
    selected = [target];
    anchor = target;
  }
  renderList();
  renderDetail();
}
function show(title, body, confirm, action, danger = false) {
  stopPreview();
  modal.innerHTML = `<div class="modalHead"><h2 id="modalTitle">${title}</h2>
    <button data-act="cancel" aria-label="閉じる">${icon("close")}</button></div>
    <div class="content">${body}</div>
    <div class="modalFoot"><button autofocus data-act="cancel">${confirm ? "キャンセル" : "閉じる"}</button>
    ${confirm ? `<button data-act="${action}" class="${danger ? "destructive" : "primary"}">${confirm}</button>` : ""}</div>`;
  if (!modal.open) modal.showModal();
  $('dialog [autofocus]').focus();
}
function edit() {
  const v = current(selected[0]);
  const exclusive = tab !== "audio";
  const choices = v.parts.map((p, n) => `
    <label class="choice"><input type="${exclusive ? "radio" : "checkbox"}" name="link" value="${n}" ${p.linked ? "checked" : ""}>
    ${p.file}</label>`).join("");
  show("関連を編集", `<p class="context">${v.file}</p>
    <p>${v.review && tab === "works" ? "動画だけが再出力されました。この版の完成版 DRT を確認してください。" :
       v.review ? "候補が複数あります。このクリップに対応する XML を選んでください。" : "一緒に扱うファイルを選んでください。"}</p>
    ${choices}
    ${exclusive ? `<label class="choice"><input type="radio" name="link" value="-1" ${!v.review && !linked(v).length ? "checked" : ""}>関連付けない</label>` : ""}
    <p class="note">関連を外してもファイルは残ります。</p>`, "決定", "apply");
  if (v.review) {
    const apply = $('dialog [data-act="apply"]');
    apply.disabled = true;
    modal.querySelectorAll("input").forEach((el) => el.onchange = () => apply.disabled = false);
  }
}
function newAudio() {
  return audio(data.audio.length + 1, "次は、灯台の上から港を眺めてみます。", ["txt", "lab"], "0:04");
}
function importSample() {
  const sample = newAudio();
  show("音声を取り込む", `<p>新しい WAV の隣に付属ファイルが 2 件あります。</p>
    <label class="choice"><input id="include" type="checkbox" checked>付属ファイルも含める</label><div id="preview"></div>`,
    "取り込む", "accept");
  function update() {
    const files = $("#include").checked ? withParts(current(sample)) : [current(sample).file];
    $("#preview").innerHTML = files.map((f) => fileRow(f)).join("");
    $('[data-act="accept"]').textContent = files.length + " ファイルを取り込む";
  }
  $("#include").onchange = update;
  update();
}
function groups(whole, include) {
  return selected.flatMap((item) => {
    const versions = whole ? live(item) : [current(item)];
    const rows = versions.map((v) => ({
      label: item.title ? item.title + " ／ " + v.name : v.file,
      files: include ? withParts(v) : [v.file], blocked: include && v.review,
    }));
    if (whole && item.extras.length) rows.push({ label: item.title + " ／ 作品共通", files: item.extras });
    return rows;
  });
}
function plan(trash, includeParts = false) {
  const scope = trash && tab === "works" ?
    `<div class="segments"><button data-act="scope" aria-pressed="true">選択中の版</button>
      <button data-act="scope" aria-pressed="false">作品全体</button></div>` : "";
  show(trash ? "ゴミ箱に入れますか？" : "ドラッグの内容", scope +
    (trash ? "" : '<label class="choice"><input id="include" type="checkbox">付属ファイルも含める</label>') +
    '<div id="preview"></div>', trash ? "ゴミ箱に入れる" : "渡してみる", trash ? "move" : "send", trash);
  let whole = false;
  function update() {
    const rows = groups(whole, trash || $("#include").checked);
    const count = new Set(rows.flatMap((row) => row.files)).size;
    const blocked = rows.some((row) => row.blocked);
    const used = [...new Set(selected.map((i) => i.used).filter(Boolean))];
    const button = $("dialog .modalFoot button:last-child");
    button.disabled = blocked;
    button.dataset.whole = String(whole);
    const unit = tab === "works" ? (whole ? " 作品" : " 版") : " 件";
    $("#preview").innerHTML = `
      <h3>${selected.length}${unit}を選択中 ・ ${blocked ? "要確認" : "計 " + count + " ファイル"}</h3>
      ${blocked ? '<p class="warning">未確認の組があります。詳細の「関連を編集」で対応を確認してください。</p>' : ""}
      ${trash && used.length ? `<p class="warning">「${used.join("」「")}」で使用中です。リンクが切れる可能性があります。</p>` : ""}
      ${rows.map((row) => `<div class="group"><strong>${row.label}</strong>
        <small>${icon("folder")}見本 ／ ${types[tab][0]}</small>
        ${row.files.map((f) => fileRow(f)).join("")}
        ${row.blocked ? badge("warning", "組み合わせを要確認") : ""}</div>`).join("")}
      <p class="note">${trash ? "付属もまとめて移動します。使用履歴は残ります。" : "一覧順に本体から渡します。"}${tab === "works" ? "使用素材やプロジェクトは含みません。" : ""}</p>
      <small>操作見本のため、実ファイルは${trash ? "移動しません" : "渡しません"}。</small>`;
  }
  if (scope) modal.querySelectorAll('[data-act="scope"]').forEach((b, n, buttons) => b.onclick = () => {
    whole = n === 1;
    buttons.forEach((el) => el.setAttribute("aria-pressed", String(el === b)));
    update();
  });
  if (!trash) {
    $("#include").checked = includeParts;
    $("#include").onchange = update;
  }
  update();
}
function move(whole) {
  if (groups(whole, true).some((row) => row.blocked)) return;
  const changes = selected.map((item) => ({ item, active: current(item), removed: whole ? live(item) : [current(item)] }));
  undo = { changes, tab };
  for (const { item, removed } of changes) {
    removed.forEach((v) => v.removed = true);
    item.active = null;
  }
  modal.close();
  closeDetail();
  multi = false;
  changeTab();
  notice("見本のゴミ箱に移動しました");
}
function restore() {
  if (!undo) return;
  for (const { item, active, removed } of undo.changes) {
    removed.forEach((v) => v.removed = false);
    item.active = active;
  }
  location.hash = undo.tab;
  undo = null;
  changeTab();
  notice("直前に移動したファイルを戻しました");
}
function help() {
  show("操作見本の試し方", `<h3>一覧で再生・ドラッグ</h3>
    <p>コンパクト表示ではクリックで再生、もう一度で一時停止。行や画像をそのままドラッグすると本体のみ、下の「付属込み」からは組ごと渡せます。表示された枠にドロップして試してください。</p>
    <h3>右クリックと「…」</h3>
    <p>詳細・編集、Finder で表示、別のアプリで開く、ゴミ箱への移動を選べます。詳細では個々の付属ファイルも右クリックできます。</p>
    <h3>素材</h3>
    <p>「灯台」や <code>has:txt -has:lab</code> で検索。詳細から本文をコピーできます。「取り込み」で架空の音声を追加できます。</p>
    <h3>撮影映像</h3><p>A003 を選び、対応する XML を「関連を編集」で決めます。</p>
    <h3>作品</h3><p>「灯台のある島へ」の本編とショート版を切り替え、完成動画と DRT の組を比べてください。</p>
    <h3>受け渡しとゴミ箱</h3><p>「ドラッグの内容を確認」で付属の有無を切り替えます。ゴミ箱では付属もまとめて移動します。</p>
    <small>音声は端末内の日本語音声で読み上げます。非対応時は再生位置のみ。動画は絵を動かした見本です。ファイル操作は見本内のみです。「セリフをコピー」は実際にクリップボードに書き込みます。リセットまたは再読み込みで見本に戻ります。</small>
    ${undo ? '<p><button data-act="restore">直前の移動を戻す</button></p>' : ""}`);
}

const actions = {
  ...fileActions,
  theme() {
    const root = document.documentElement;
    root.dataset.theme = root.dataset.theme === "main" ? "dawn" : "main";
    render();
  },
  compact() { app.classList.toggle("compact"); closeDetail(); render(); },
  reset() { data = samples(); undo = null; changeTab(); notice("見本を初期状態に戻しました"); },
  restore, help, edit,
  multi() { multi = !multi; if (!multi) selected = selected.slice(0, 1); render(); },
  select(b, n, e) {
    if (app.clientWidth <= 720 && !multi && !e.shiftKey && !e.metaKey && !e.ctrlKey) preview(n);
    else select(n, e);
  },
  remove(b, n) { selected = selected.filter((i) => i !== visible[n]); render(); },
  star(b, n) { visible[n].star = !visible[n].star; render(); },
  version(b, n) { selected[0].active = live(selected[0])[n]; render(); },
  detail() {
    app.classList.add("show-detail");
    renderDetail();
    $("#inspector").focus({ preventScroll: true });
  },
  back: closeDetail,
  filter() { show("絞り込み", '<div id="choices">' + $("#filters").innerHTML + "</div>"); },
  filterBy(b) { filter = b.dataset.key; modal.close(); render(); $("#list").scrollTop = 0; },
  clear() { input.value = ""; filter = "all"; render(); },
  cancel() { modal.close(); },
  apply() {
    const v = current(selected[0]);
    const checked = [...modal.querySelectorAll("input:checked")].map((el) => Number(el.value));
    v.parts.forEach((p, n) => p.linked = checked.includes(n));
    v.review = false;
    modal.close();
    render();
    if (!selected.length) closeDetail();
    notice("関連を更新しました");
  },
  async copy() {
    const speech = textOf(selected[0]);
    if (!speech) return;
    try {
      await navigator.clipboard.writeText(speech);
      notice("セリフをコピーしました");
    } catch {
      show("セリフをコピー", "<p>本文を選択してコピーしてください。</p><p class='context'>" + speech + "</p>");
    }
  },
  used() {
    const work = data.works.find((i) => i.title === selected[0].used);
    if (!live(work).length) return notice("この作品は見本のゴミ箱にあります");
    location.hash = "works";
    window.addEventListener("hashchange", () => {
      selected = [work];
      render();
      app.classList.add("show-detail");
    }, { once: true });
  },
  import: importSample,
  accept() {
    const item = newAudio();
    if (!$("#include").checked) current(item).parts = [];
    data.audio.unshift(item);
    changeTab();
    notice("音声 1 件を取り込みました");
  },
  transfer(b) { plan(false, b.dataset.drag === "all"); },
  one(b, n) {
    show("単体でドラッグ", fileRow(withParts(current(selected[0]))[n]) +
      "<p>この 1 ファイルだけを渡します。実ファイルには影響しません。</p>", "渡してみる", "send");
  },
  send() { modal.close(); notice("受け渡しの見本が完了しました"); },
  trash() { plan(true); },
  move(b) { move(b.dataset.whole === "true"); },
};
document.addEventListener("click", (event) => {
  const b = event.target.closest("[data-act]");
  hideMenu();
  if (b) actions[b.dataset.act]?.(b, Number(b.dataset.n), event);
});
input.oninput = () => { render(); $("#list").scrollTop = 0; };
window.addEventListener("hashchange", changeTab);
window.addEventListener("keydown", (event) => {
  if (modal.open || event.isComposing || handleActionKey(event)) return;
  if (event.key === "Escape") closeDetail();
  if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === "f") {
    event.preventDefault();
    closeDetail();
    input.focus();
    input.select();
  }
  if (event.target === input || !visible.length) return;
  if (event.key === "ArrowDown" || event.key === "ArrowUp") {
    event.preventDefault();
    const n = visible.indexOf(selected.at(-1)) + (event.key === "ArrowDown" ? 1 : -1);
    if (visible[n]) {
      select(n, event);
      $("#list").children[n].scrollIntoView({ block: "nearest" });
    }
  }
});
initializeActions();
changeTab();
