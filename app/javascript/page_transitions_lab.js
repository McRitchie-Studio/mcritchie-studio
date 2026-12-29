// The try-it panel for seeded page transitions, drawn only in development
// (layouts/_page_transition_lab). It picks a style or an app's seeded family, sets
// the speed, and names what just played. Choices live in localStorage, on this
// browser only. Built with the DOM, so it needs no inline script under CSP.
import { DIRECTIONS, STYLES } from "page_transitions";

// The sets the owner picked from the Codrops demo. The seed picks one for the whole app.
const FADES = ["fade-left", "fade-right", "fade-top", "fade-bottom"];
const ROOMS = ["room-left", "room-right", "room-top", "room-bottom"];
const UNFOLDS = ["unfold-left", "unfold-right", "unfold-top", "unfold-bottom"];
const FAMILIES = {
  "McRitchie Studio: left": { seed: "mcritchie-studio", styles: DIRECTIONS.left, random: true },
  "Turf Monster: right": { seed: "turf-monster", styles: DIRECTIONS.right, random: true },
  "Cyvasse: top": { seed: "cyvasse", styles: DIRECTIONS.top, random: true },
  "Commercial Welding: bottom": { seed: "commercial-welding", styles: DIRECTIONS.bottom, random: true },
  "Random: fades and unfolds": { seed: "mcritchie-studio", styles: [...FADES, ...UNFOLDS], random: true },
  "Random: four unfolds": { seed: "mcritchie-studio", styles: UNFOLDS, random: true },
  "Four unfolds": { seed: "mcritchie-studio", styles: UNFOLDS },
  "Four rooms": { seed: "mcritchie-studio", styles: ROOMS },
  "Four fades": { seed: "mcritchie-studio", styles: FADES },
  "All three sets": { seed: "mcritchie-studio", styles: [...UNFOLDS, ...ROOMS, ...FADES] },
  "Every style": { seed: "any", styles: [...STYLES] },
};
// A new version shows a new default style to a browser that saved the old one.
const KEY = "pageTransitionLabV11";

function load() {
  try { return JSON.parse(localStorage.getItem(KEY)) || {}; } catch { return {}; }
}

let state = { mode: "McRitchie Studio: left", seed: "", duration: "700", ...load() };
let last = "";

function apply() {
  const family = FAMILIES[state.mode];
  window.pageTransitionOverride = family
    ? { seed: state.seed || family.seed, styles: family.styles, random: family.random, duration: state.duration }
    : { style: state.mode, duration: state.duration };
  localStorage.setItem(KEY, JSON.stringify(state));
}

function field(label, control) {
  const wrap = document.createElement("label");
  wrap.style.cssText = "display:flex;justify-content:space-between;align-items:center;gap:.5rem";
  wrap.append(label, control);
  return wrap;
}

function select(options, value, onChange, testName) {
  const el = document.createElement("select");
  el.dataset.test = testName;
  el.style.cssText = "background:#222;color:#fff;border:1px solid #555;border-radius:4px;padding:2px 4px;max-width:10rem";
  options.forEach(([text, val]) => el.add(new Option(text, val, false, val === value)));
  el.addEventListener("change", () => onChange(el.value));
  return el;
}

function draw() {
  document.getElementById("page-transition-lab")?.remove();
  const panel = document.createElement("div");
  panel.id = "page-transition-lab";
  panel.dataset.test = "page-transition-lab";
  panel.style.cssText = "position:fixed;right:12px;bottom:12px;z-index:9999;width:15rem;padding:.75rem;border-radius:8px;" +
    "background:rgba(17,17,17,.92);color:#fff;font:12px/1.4 system-ui;display:grid;gap:.4rem";

  const title = document.createElement("strong");
  title.textContent = "Page transitions (local only)";

  const modes = [
    ...Object.keys(FAMILIES).map((name) => [FAMILIES[name].random ? name : `Seeded: ${name}`, name]),
    ...STYLES.map((name) => [`Style: ${name}`, name]),
  ];
  const mode = select(modes, state.mode, (value) => { state.mode = value; apply(); draw(); }, "lab-mode");

  const seed = document.createElement("input");
  seed.value = state.seed;
  seed.placeholder = FAMILIES[state.mode]?.seed ?? "not used";
  seed.disabled = !FAMILIES[state.mode];
  seed.dataset.test = "lab-seed";
  seed.style.cssText = "background:#222;color:#fff;border:1px solid #555;border-radius:4px;padding:2px 4px;width:9rem";
  seed.addEventListener("input", () => { state.seed = seed.value; apply(); });

  const speed = select([["Quick 350ms", "350"], ["Medium 500ms", "500"], ["Standard 700ms", "700"], ["Rooms 800ms", "800"], ["Slow 1200ms", "1200"]], state.duration,
    (value) => { state.duration = value; apply(); }, "lab-speed");

  const path = window.location.pathname;
  const go = document.createElement("a");
  go.href = path === "/chat" ? "/" : "/chat";
  go.textContent = path === "/chat" ? "Go to /" : "Go to /chat";
  go.dataset.test = "lab-go";
  go.style.cssText = "display:block;text-align:center;background:#fff;color:#111;border-radius:4px;padding:4px;font-weight:600;text-decoration:none";

  const played = document.createElement("div");
  played.dataset.test = "lab-played";
  played.style.opacity = ".8";
  played.textContent = last || "Nothing played yet.";

  panel.append(title, field("Mode", mode), field("Seed", seed), field("Speed", speed), go, played);
  document.body.append(panel);
}

document.addEventListener("page-transition:play", (event) => {
  const { style, from, to } = event.detail;
  last = `Played ${style}: ${from} to ${to}`;
});
document.addEventListener("turbo:load", draw);
apply();
draw();
