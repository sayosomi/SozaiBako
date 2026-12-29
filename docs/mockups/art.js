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
