"use strict";

// 見本の再生は一覧の中だけで行う。読み上げには端末内の日本語音声だけを使う。
let playback;
function stopPreview() {
  if (!playback) return;
  const { row, voice } = playback;
  playback = null;
  row.classList.remove("playing", "paused");
  const player = row.querySelector(".player");
  if (player) player.innerHTML = icon("play");
  if (voice) {
    speechSynthesis.cancel();
    speechSynthesis.resume();
  }
}
function preview(n) {
  const item = visible[n];
  if (!item) return;
  if (playback?.item === item) {
    const { row, voice } = playback;
    const paused = row.classList.toggle("paused");
    if (voice) paused ? speechSynthesis.pause() : speechSynthesis.resume();
    const player = row.querySelector(".player");
    if (player) player.innerHTML = icon(paused ? "play" : "pause");
    return;
  }
  if (!multi) {
    selected = [item];
    anchor = item;
    renderList();
    renderDetail();
  } else stopPreview();

  const row = $("#list").children[n];
  const [minutes, seconds] = current(item).duration.split(":").map(Number);
  const state = { row, item };
  playback = state;
  row.style.setProperty("--length", (minutes * 60 + seconds) + "s");
  row.classList.add("playing");
  row.onanimationend = (e) => {
    if (state === playback && !state.voice && e.animationName === "progress") stopPreview();
  };
  if (tab !== "audio") return;
  row.querySelector(".player").innerHTML = icon("pause");
  const voice = window.speechSynthesis?.getVoices().find((v) => v.localService && /^ja\b/i.test(v.lang));
  if (!voice) return notice("端末内の日本語音声がないため、再生位置のみ表示します");
  const samples = { 6: "島の向こうから、船が見えます。", 7: "港までは、あと少しです。" };
  const speech = new SpeechSynthesisUtterance(item.speech || samples[item.id]);
  speech.lang = voice.lang;
  speech.voice = voice;
  state.voice = speech;
  speech.onend = () => { if (state === playback) stopPreview(); };
  speech.onerror = () => {
    if (state !== playback) return;
    state.voice = null;
    notice("読み上げが使えないため、再生位置のみ表示します");
  };
  speechSynthesis.speak(speech);
}

function renderHandles() {
  const count = selected.length;
  const files = selected.flatMap((i) => withParts(current(i)));
  const review = selected.some((i) => current(i).review);
  const disabled = count ? "" : "disabled";
  $("#selection").innerHTML = `
    <button class="handle" data-act="transfer" data-drag="main" ${disabled} title="本体をドラッグ。クリックで内訳を確認">
      ${icon("drag")}本体 ${count}</button>
    <button class="handle" data-act="transfer" data-drag="all" ${review || files.length === count ? "disabled" : ""}
      title="本体と付属をドラッグ。クリックで内訳を確認">${icon("pair")}${review ? "要確認" : "付属込み " + files.length}</button>
    <span class="hint">ドラッグで渡す</span>
    ${undo ? '<button data-act="restore" aria-label="移動を戻す" title="移動を戻す">' + icon("undo") + '</button>' : ""}
    <button data-act="detail" ${disabled} title="詳細を表示" aria-label="詳細を開く">${icon("info")}</button>
    <button data-act="menu" ${disabled} aria-label="その他の操作" aria-haspopup="menu" title="その他の操作（右クリック）">${icon("more")}</button>`;
}

// 押した時点では選択と再生を変えない。移動が閾値を超えたときだけ見本用ドロップ先を出す。
let gesture;
function beginGesture(e) {
  const source = e.target.closest(".pick, [data-drag], [data-act=one]");
  if (!source || source.disabled || e.button !== 0 || e.pointerType === "touch" || e.ctrlKey) return;
  const i = visible[Number(source.dataset.n)];
  let files;
  if (source.matches(".pick")) {
    files = (selected.includes(i) ? selected : [i]).map((item) => current(item).file);
  } else if (source.dataset.act === "one") {
    files = [withParts(current(selected[0]))[Number(source.dataset.n)]];
  } else {
    files = selected.flatMap((item) => source.dataset.drag === "all" ? withParts(current(item)) : [current(item).file]);
  }
  gesture = { source, files, id: e.pointerId, x: e.clientX, y: e.clientY, moving: false };
  source.setPointerCapture(e.pointerId);
}
function moveGesture(e) {
  if (!gesture || e.pointerId !== gesture.id) return;
  const { x, y, files } = gesture;
  const zone = $("#dropZone"), label = $("#dragLabel");
  if (!gesture.moving) {
    if (Math.hypot(e.clientX - x, e.clientY - y) < 4) return;
    gesture.moving = true;
    zone.hidden = label.hidden = false;
    zone.classList.toggle("upper", y > innerHeight / 2);
    label.textContent = files.length + " ファイル ・ " + files.join("、");
    document.body.classList.add("dragging");
  }
  label.style.left = Math.max(5, Math.min(e.clientX + 12, innerWidth - label.offsetWidth - 6)) + "px";
  label.style.top = Math.max(5, e.clientY - 40) + "px";
  zone.classList.toggle("over", overZone(e));
}
function overZone(e) {
  const rect = $("#dropZone").getBoundingClientRect();
  return e.clientX >= rect.left && e.clientX <= rect.right && e.clientY >= rect.top && e.clientY <= rect.bottom;
}
function endGesture(e) {
  if (!gesture) return;
  const { moving, files } = gesture;
  gesture = null;
  if (!moving) return;
  const done = e.type === "pointerup" && overZone(e);
  $("#dropZone").hidden = $("#dragLabel").hidden = true;
  document.body.classList.remove("dragging");
  notice(done ? files.length + " ファイルを渡しました（見本）" : "ドラッグをキャンセルしました");
  // ドロップ後にブラウザが発行する click で再生・詳細表示を始めない。
  suppressClick = true;
}
let suppressClick = false;

const menu = document.querySelector("#context");
let menuFiles = [];
let menuScroll;
function hideMenu() { menu.hidden = true; }
function scrollPosition() { return [$("#list").scrollTop, $("#detail").scrollTop]; }
function closeWhenScrolled() {
  if (!menu.hidden && scrollPosition().some((top, i) => top !== menuScroll[i])) hideMenu();
}
function menuItem(action, symbol, label, kind = "") {
  return `<button role="menuitem" data-act="${action}" class="${kind}">${icon(symbol)}${label}</button>`;
}
function openMenu(x, y, singleFile) {
  const item = selected[0];
  if (!item) return;
  menuFiles = singleFile ? [singleFile] : selected.map((i) => current(i).file);
  const many = selected.length > 1;
  const v = current(item);
  const title = menuFiles.length === 1 ? menuFiles[0] : menuFiles.length + " 件の本体";
  const rows = [
    `<small>${title}</small>`,
    menuItem("finder", "folder", "Finder で表示"),
    menuItem("openDefault", "open", "デフォルトのアプリで開く"),
    menuItem("openWith", "next", "このアプリケーションで開く…"),
  ];
  if (!singleFile) {
    rows.push("<hr>", menuItem("detail", "info", "詳細を表示"));
    if (!many) {
      rows.push(menuItem("metadata", "pen", "情報を編集…"));
      if (v.parts.length) rows.push(menuItem("edit", "pair", "付属ファイルの関連を編集…"));
      if (textOf(item)) rows.push(menuItem("copy", "copy", "セリフをコピー"));
    }
    rows.push("<hr>", menuItem("trash", "trash", "ゴミ箱に入れる…", "danger"));
  }
  menu.innerHTML = rows.join("");
  // 右クリック前にスクロールした分の遅れて届いたイベントでは閉じない。
  menuScroll = scrollPosition();
  menu.hidden = false;
  menu.style.left = Math.max(6, Math.min(x, innerWidth - menu.offsetWidth - 6)) + "px";
  menu.style.top = Math.max(6, Math.min(y, innerHeight - menu.offsetHeight - 6)) + "px";
  menu.querySelector("button").focus({ preventScroll: true });
}
function contextClick(e) {
  const card = e.target.closest("#list article");
  const file = e.target.closest("#detail [data-act=one]");
  if (!card && !file) return;
  e.preventDefault();
  if (card) {
    const target = visible[Number(card.querySelector(".pick").dataset.n)];
    if (!selected.includes(target)) {
      selected = [target];
      anchor = target;
      renderList();
      renderDetail();
    }
  }
  const name = file && withParts(current(selected[0]))[Number(file.dataset.n)];
  openMenu(e.clientX, e.clientY, name);
}

function openExample(destination) {
  show(destination, '<p class="context">見本 ／ ' + types[tab][0] + '</p>' +
    menuFiles.map((name) => fileRow(name)).join("") +
    '<p class="note">操作見本です。Finder やアプリは起動しません。</p>');
}
function editMetadata() {
  const i = selected[0];
  show("情報を編集", `<label class="field">表示名<input id="displayName" maxlength="50"></label>
    <label class="field">メモ<textarea id="memo" rows="4" maxlength="500"></textarea></label>
    <p class="note">見本の中でだけ変更します。実ファイル名は変わりません。</p>`, "保存", "saveMetadata");
  $("#displayName").value = i.displayName || "";
  $("#displayName").placeholder = i.title || current(i).file;
  $("#memo").value = i.memo || "";
  $("#displayName").focus();
}
const fileActions = {
  play(b, n) { preview(n); },
  menu(b) {
    const r = b.getBoundingClientRect();
    openMenu(r.left, r.bottom);
  },
  finder() { openExample("Finder で表示"); },
  openDefault() { openExample("デフォルトのアプリで開く"); },
  openWith() {
    const types = menuFiles.map(ext);
    const apps = types.every((t) => ["TXT", "LAB", "XML"].includes(t)) ? ["テキストエディット", "Visual Studio Code"] :
      types.includes("DRT") ? ["DaVinci Resolve"] : ["QuickTime Player", "VLC"];
    show("このアプリケーションで開く", menuFiles.map((name) => fileRow(name)).join("") +
      '<p class="note">アプリの候補は見本です。</p>' +
      apps.map((label) => `<button class="choice" data-act="chooseApp">${icon("open")}${label}</button>`).join(""));
  },
  chooseApp(button) { openExample(button.textContent + " で開く"); },
  metadata: editMetadata,
  saveMetadata() {
    selected[0].displayName = $("#displayName").value.trim();
    selected[0].memo = $("#memo").value.trim();
    modal.close();
    render();
    notice("見本の情報を保存しました");
  },
};
function handleActionKey(e) {
  if (gesture?.moving) {
    e.preventDefault();
    if (e.key === "Escape") endGesture(e);
    return true;
  }
  if (!menu.hidden) {
    if (e.key === "Escape" || e.key === "Tab") {
      hideMenu();
      e.preventDefault();
    } else if (e.key === "ArrowDown" || e.key === "ArrowUp") {
      e.preventDefault();
      const choices = [...menu.querySelectorAll("button")];
      const step = e.key === "ArrowDown" ? 1 : -1;
      choices[(choices.indexOf(document.activeElement) + step + choices.length) % choices.length].focus();
    }
    return true;
  }
  if (e.target === input || !selected.length) return false;
  if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "i") {
    e.preventDefault();
    if (app.classList.contains("show-detail")) closeDetail();
    else actions.detail();
    return true;
  }
  if (e.code === "Space" && !e.target.closest("button,a")) {
    e.preventDefault();
    if (!e.repeat && selected.length === 1) preview(visible.indexOf(selected[0]));
    return true;
  }
  return false;
}
function initializeActions() {
  if (new URLSearchParams(location.search).has("compact")) app.classList.add("compact");
  $("#inspector").tabIndex = -1;
  window.speechSynthesis?.getVoices();
  document.addEventListener("contextmenu", contextClick);
  document.addEventListener("pointerdown", (e) => {
    suppressClick = false;
    if (menu.hidden) beginGesture(e);
    else if (!menu.contains(e.target)) {
      hideMenu();
      suppressClick = true;
    }
  });
  document.addEventListener("click", (e) => {
    if (!suppressClick || !e.detail) return;
    suppressClick = false;
    e.stopImmediatePropagation();
    e.preventDefault();
  }, true);
  document.addEventListener("pointermove", moveGesture);
  document.addEventListener("pointerup", endGesture);
  document.addEventListener("pointercancel", endGesture);
  window.addEventListener("blur", (e) => { endGesture(e); hideMenu(); });
  window.addEventListener("resize", hideMenu);
  $("#detail").addEventListener("scroll", closeWhenScrolled);
  document.addEventListener("visibilitychange", () => { if (document.hidden) stopPreview(); });
  $("#list").addEventListener("scroll", closeWhenScrolled);
}
