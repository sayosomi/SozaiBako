const data = sample.materials();
const panels = [...document.querySelectorAll(".panel")];
const [grid, music] = panels;
grid
  .querySelectorAll("[data-illustration]")
  .forEach((el) => (el.src = data[Number(el.dataset.illustration)].src));
music.querySelectorAll(".wave svg").forEach((wave, i) => {
  wave.innerHTML = data[i + 9].heights
    .map((v, x) => {
      const h = (v ** 1.4 * 22.5).toFixed(1);
      const color = i === 1 && x < 33 ? 'fill="var(--playback)"' : "";
      return `<rect x="${x * 3}" y="${(23 - h) / 2}" width="1.8" height="${h}" rx=".85" ${color}/>`;
    })
    .join("");
});
function show(view) {
  grid.classList.toggle("large", view === "wide");
  grid.hidden = view === "audio";
  music.hidden = !grid.hidden;
  for (const id of ["dense", "wide", "audio"])
    document.getElementById(id).setAttribute("aria-pressed", String(id === view));
}
for (const panel of panels) {
  panel.querySelectorAll(".filter").forEach((el) => {
    if (el.textContent === "画像") el.onclick = () => show("dense");
    if (el.textContent === "BGM") el.onclick = () => show("audio");
  });
  panel
    .querySelectorAll(".switch span")
    .forEach(
      (el, i) => (el.onclick = () => (location.href = ["materials.html", "footage.html", "works.html"][i])),
    );
  panel.querySelector(".tools svg:last-child").onclick = () => (location.href = "materials.html");
}
grid.querySelectorAll(".tile").forEach(
  (el) =>
    (el.onclick = () => {
      grid.querySelector(".tile.chosen").classList.remove("chosen");
      el.classList.add("chosen");
    }),
);
for (const id of ["dense", "wide", "audio"]) document.getElementById(id).onclick = () => show(id);
const theme = document.getElementById("theme");
theme.onclick = () => {
  const light = document.body.classList.toggle("light");
  theme.textContent = light ? "ダークへ" : "ライトへ";
  panels.forEach((el) => {
    el.classList.toggle("dawn", light);
    el.classList.toggle("main", !light);
  });
};
show("dense");
