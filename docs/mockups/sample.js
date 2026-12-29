// 架空の図形、風景、波形と台帳。手元の素材にはアクセスしない。
const sample = (() => {
  const svg = (shape, bounds = "0 0 160 160") =>
    "data:image/svg+xml;charset=utf-8," +
    encodeURIComponent(
      `<svg xmlns="http://www.w3.org/2000/svg" viewBox="${bounds}">${shape}</svg>`,
    ).replaceAll("'", "%27");
  const palette = [
    ["#aacbe9", "#fff2ce", "#326282", "#488d96", "#f7a587"],
    ["#453B73", "#eac2df", "#292448", "#74518a", "#e09f6a"],
    ["#ffc3a1", "#fff3bf", "#805978", "#c7757c", "#9d5678"],
    ["#80cbc0", "#fcf4ce", "#245866", "#46857d", "#f6b981"],
    ["#e5c7eb", "#fcf0ed", "#57528a", "#a991c1", "#ffeeab"],
    ["#5888a6", "#bddbe5", "#244861", "#426587", "#f5c48f"],
  ];
  const disc = (x, y, r, fill) => `<circle cx="${x}" cy="${y}" r="${r}" fill="${fill}"/>`;
  const paths = [
    '<path d="M0 0 Q-26 -44 0 -64 Q26 -44 0 0Z"/>',
    '<ellipse cx="0" cy="-34" rx="16" ry="25"/>',
    '<path d="M0 0 Q-31 -33 0 -60 Q30 -33 0 0"/>',
  ];
  // 花・天体の透明な図形でサムネイルの余白と透過を確認する。
  function icon(i) {
    const [sky, sun, dark, leaf, glow] = palette[i % 6];
    const n = [6, 5, 8, 4, 7, 6, 5, 9, 4][i];
    const petals = Array.from(
      { length: n },
      (_, j) =>
        `<g transform="rotate(${(360 * j) / n})" fill="${j % 2 ? leaf : sky}" stroke="${dark}" stroke-width="2.5">${paths[i % 3]}</g>`,
    ).join("");
    return svg(
      `<g transform="translate(80 80) rotate(${i * 19})">${petals}${disc(0, 0, 20, dark)}${disc(0, 0, 16, sun)}${disc(-3, -3, 9, glow)}${disc(-6, -6, 4, sun)}</g>`,
    );
  }
  // 風景内の帆船・太陽を動かし、左右にたどる動作に変化をつける。
  function scene(seed, f) {
    const [sky, sun, dark, leaf, glow] = palette[seed % 6];
    let x = 43 + f * 24,
      y = 98 + (seed % 3) * 4,
      cx = 40 + ((seed * 63) % 245),
      cy = 34 + f * 2;
    const ripples = Array.from(
      { length: 14 },
      (_, i) =>
        `<path d="M${(i * 137 + f * 3) % 300} ${122 + ((i * 11) % 55)}h${8 + ((i * 19) % 29)}" stroke="${sun}" opacity=".5" stroke-width="2"/>`,
    ).join("");
    return svg(
      `<rect width="320" height="180" fill="${sky}"/>${disc(cx, cy, 23, sun)}
 <path d="M0 85L${(seed * 27) % 60} 60 90 97 165 48 265 93 320 58V120H0" fill="${leaf}"/>
 <path d="M0 61Q79 96 125 105T320 76V130H0" fill="${dark}"/>
 <path d="M0 114H320V180H0" fill="${leaf}"/>${ripples}
 <path d="M0 147Q56 125 113 153T320 137V180H0" opacity=".46" fill="${dark}"/>
 <g transform="translate(${x} ${y})"><path d="M0 24V-30" stroke="${dark}" stroke-width="3"/>
 <path d="M-3 -30L-29 16H-3" fill="${sun}"/><path d="M3 -16L23 16H3" fill="${glow}"/>
 <path d="M-33 20H30L18 32H-21Z" fill="${dark}"/><path d="M-26 36H23" stroke="${sun}" stroke-width="2"/></g>`,
      "0 0 320 180",
    );
  }
  function materials() {
    const titles = [
      "花びら",
      "日だまり",
      "すいれん",
      "風車",
      "星の庭",
      "夜露",
      "もみじ",
      "月の輪",
      "春の風",
      "デモ曲 A",
      "デモ曲 B",
      "デモ曲 C",
      "デモ曲 D",
      "デモ曲 E",
      "デモ曲 F",
    ];
    return titles.map((title, id) => {
      const music = id > 8;
      const common = {
        title,
        id,
        cat: music ? "bgm" : "img",
        fav: [0, 4, 6, 9, 11].includes(id),
        name: "sample-" + id + (music ? ".wav" : ".svg"),
        url: id % 3 === 1 ? "https://example.invalid/demo/" + id : "",
        origin: "候補",
        bytes: 20480 * (id + 1),
        author: "見本工房",
        note: id === 1 ? "タイトル画面の飾り。" : "",
        nico: "",
        tags: music ? ["日常", "散歩"] : ["花模様", id % 2 ? "日常" : "リアクション", id % 3 ? "春" : "休憩"],
      };
      if (!music) return { ...common, src: icon(id), dims: "160 × 160" };
      return {
        ...common,
        duration: 100 + id * 4,
        heights: Array.from(
          { length: 96 },
          (_, k) => 0.15 + 0.8 * Math.abs(Math.sin(k * 0.21 + id) * Math.cos(k * k * 0.71)),
        ),
      };
    });
  }
  function footage() {
    return [
      [0, "湖畔の朝", 101, 6],
      [1, "夕暮れの港", 201, 6],
      [2, "入り江", 301, 6],
      [3, "船着き場", 401, 6],
    ].flatMap(([batch, title, start, count]) =>
      Array.from({ length: count }, (_, j) => {
        const id = start + j;
        return {
          id,
          batch,
          title,
          d: batch < 2 ? "2030-04-02" : "2030-04-16",
          t: (batch % 2 ? "16" : "09") + ":" + (12 + j * 2) + ":00",
          dur: 9 + j * 5,
          model: "カメラ A",
          dim: "1920 × 1080",
          fps: "30",
          name: "TAKE-" + id + ".mp4",
          memo: "帆が見えるシーンを比較。",
          note: j === 1 ? "中央を横切る。" : "",
          fav: j === 1 || j === 4,
          ng: j === 2,
          cover: 4,
          frames: Array.from({ length: 9 }, (_, k) => scene(batch + j, k)),
        };
      }),
    );
  }
  function works() {
    const lib = {};
    function add(id, name, type, pic = "", credit = "", parent = "") {
      lib[id] = { id, name, type, pic, file: name, credit, parent };
    }
    add("boat", "TAKE-402.mp4", "撮影映像", scene(4, 4));
    add("flower", "日だまり", "イラスト", icon(1), "イラスト　見本工房");
    add("tune", "デモ曲 A", "BGM", "", "BGM　デモ曲 A");
    add("chime", "チャイムの例", "効果音", "", "効果音　チャイムの例", "nc000000");
    add("wave", "波の音の例", "効果音");
    add("voice", "音声の例", "合成音声", "", "ナレーション　見本音声");
    function version(id, label = "完成版") {
      return {
        id,
        label,
        name: "sample-film-" + id + ".mov",
        w: 1920,
        h: 1080,
        dur: 34 + id * 2,
        day: "2030-04-" + String(30 - id).padStart(2, "0"),
        cover: 2,
        frames: Array.from({ length: 6 }, (_, j) => scene(id, j)),
      };
    }
    const titles = [
      "水平線",
      "月明かり",
      "桃色の浜",
      "湖畔の朝",
      "遠い岬",
      "霧と帆船",
      "水面の光",
      "夕暮れの港",
      "船出",
    ];
    const items = titles.map((title, index) => {
      const id = index + 10;
      return {
        ...version(id, id === 15 ? "YouTube 版" : "完成版"),
        title,
        subs: id === 15 ? ["sample-film-15.srt"] : [],
        project: index % 3 ? "sample-project-" + id + ".drp" : "",
        favorite: [12, 15].includes(id),
        dest: index % 2 ? "ynx" : "y",
        note: "上映用と短い紹介用の書き出しを管理。",
        used: id === 15 ? ["boat", "flower", "tune", "voice", "chime"] : index % 4 === 0 ? ["tune"] : [],
        possible: id === 15 ? ["wave"] : [],
        variants: id === 15 ? [version(20, "ニコニコ版")] : [],
        records: {},
        checked: { boat: "ynx", tune: "ynx", voice: "ynx" },
        custom: {},
      };
    });
    return { lib, items, extras: [version(21), version(22)] };
  }
  return { materials, footage, works };
})();
