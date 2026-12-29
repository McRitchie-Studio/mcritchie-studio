// Seeded page transitions (task seeded-page-transition-styles). An experiment.
//
// Studio.smooth_load already makes Turbo wrap each page swap in
// document.startViewTransition. This file only picks WHICH animation that swap
// plays: it names a style on <html>, and app/assets/tailwind/page_transitions.css
// draws it. A browser without view transitions, or a visitor who asks for reduced
// motion, gets the plain swap, as today.
//
// One direction per app (Alex McRitchie, 2026-11-03: "consistency with each app but a
// difference between each app"). An app names the way its pages move, and each page
// change draws a fade or an unfold that moves that way. Nothing remembers where a
// visitor came from. A page with no <meta name="page-transition"> keeps the engine's
// default fade.

export const STYLES = Object.freeze([
  "slide", "lift", "scale", "carousel", "cube", "push",
  "flip", "fold", "room", "newspaper", "fall", "sides",
  "wipe", "ripple", "curtain", "drift", "rise", "depth",
  "fade-left", "fade-right", "fade-top", "fade-bottom",
  "room-left", "room-right", "room-top", "room-bottom",
  "unfold-left", "unfold-right", "unfold-top", "unfold-bottom",
]);

const MAX_READY_IMAGES = 12;
const READY_CAP_MS = 500;
const CURTAIN_LOGO = "/brand/icon-light.svg";
const NAMED = '[style*="view-transition-name"]';

// The way the old page leaves, and the two styles that move that way. Each pair is a
// Codrops fade and its unfold: "move to left / unfold right" leaves to the left too.
export const DIRECTIONS = Object.freeze({
  left: ["fade-left", "unfold-right"],
  right: ["fade-right", "unfold-left"],
  top: ["fade-top", "unfold-bottom"],
  bottom: ["fade-bottom", "unfold-top"],
});

// FNV-1a, 32 bit, then a finishing mix. Small and stable; this is a dealer, not a secret.
export function hash(text) {
  let value = 0x811c9dc5;
  for (const char of String(text)) {
    value ^= char.codePointAt(0);
    value = Math.imul(value, 0x01000193);
  }
  // FNV's low bits barely change with the text, and a small family reads only those,
  // so two seeds dealt alike. This finishing mix spreads every bit into them.
  value ^= value >>> 15;
  value = Math.imul(value, 0x2c1b3c6d);
  value ^= value >>> 12;
  value = Math.imul(value, 0x297a2d39);
  value ^= value >>> 15;
  return value >>> 0;
}

export function pickStyle({ seed, styles = STYLES }) {
  if (!styles.length) return null;
  return styles[hash(seed) % styles.length];
}

// One of the family, drawn fresh for each page change. Nothing is remembered.
export function pickRandom(styles, random = Math.random) {
  if (!styles.length) return null;
  return styles[Math.floor(random() * styles.length)];
}

// The seed sets the detail too: the tilt of a wipe's edge, one of five angles.
export function pickSlant({ seed }) {
  return (hash(`slant|${seed}`) % 5 - 2) * 8;
}

// Waits on a promise, but never longer than the cap: a slow image must not hold a
// click hostage. Past the cap the swap goes ahead, as it would have without this.
export function withCap(promise, ms, timer = setTimeout) {
  return Promise.race([promise, new Promise((done) => timer(done, ms))]);
}

function loadImage(doc, src) {
  const img = doc.createElement("img");
  img.src = src;
  return img.decode().catch(() => {});
}

// The incoming page's eager images, loaded and decoded in this document before the
// swap, so the transition's new page is finished rather than filling in as it moves.
// The incoming body is inert, so each image (with its <picture>, for the source the
// browser would choose) is copied here to load. Marked decoding=sync, the real one
// then paints with its first frame.
function readyImages(doc, body, style) {
  const images = [...body.querySelectorAll("img")].filter((img) => img.loading !== "lazy" && img.getAttribute("src")).slice(0, MAX_READY_IMAGES);
  const loads = images.map((img) => {
    img.decoding = "sync";
    const source = img.closest("picture") || img;
    const copy = doc.importNode(source, true);
    const loader = copy.tagName === "IMG" ? copy : copy.querySelector("img");
    return loader.decode().catch(() => {});
  });
  // The curtain's logo is a CSS background, so nothing else would load it ahead of the move.
  const logo = style === "curtain" ? loadImage(doc, CURTAIN_LOGO) : null;
  return Promise.all([...loads, logo, doc.fonts?.ready]);
}

// A named element on both pages (the agent chats' portrait and composer) means these
// pages have a morph of their own, so a style would only fight it.
function sharesNamedElement(doc, body) {
  return [...body.querySelectorAll(NAMED)].some((el) => {
    const name = el.style.viewTransitionName;
    return name && [...doc.querySelectorAll(NAMED)].some((here) => here.style.viewTransitionName === name);
  });
}

// The curtain's doors: side doors or top and bottom, by the same deal as the tilt.
export function pickAxis({ seed }) {
  return pickSlant({ seed }) % 16 === 0 ? "x" : "y";
}

function config(doc) {
  const meta = doc.querySelector('meta[name="page-transition"]');
  if (!meta) return null;
  const override = doc.defaultView.pageTransitionOverride;
  return {
    seed: override?.seed ?? meta.dataset.seed,
    styles: override?.styles ?? DIRECTIONS[meta.dataset.direction] ?? (meta.dataset.styles || "").split(" ").filter(Boolean),
    style: override?.style,
    random: override?.random ?? meta.dataset.random === "true",
    duration: override?.duration ?? meta.dataset.duration,
    color: override?.color,
  };
}

// The plan for one visit, or null to leave the swap alone. A same-page visit (a
// Turbo refresh, a poll) plays nothing: it is not a page change.
export function planVisit(settings, from, to, random = Math.random) {
  if (!settings || from === to) return null;
  const style = settings.style || (settings.random
    ? pickRandom(settings.styles, random)
    : pickStyle({ seed: settings.seed, styles: settings.styles }));
  if (!style) return null;
  return {
    style,
    duration: settings.duration,
    slant: pickSlant({ seed: settings.seed }),
    axis: pickAxis({ seed: settings.seed }),
    color: settings.color,
  };
}

export function install(doc) {
  const root = doc.documentElement;
  let target = null;

  // Where the ripple opens from. A keyboard visit has no point, so it opens from the centre.
  doc.addEventListener("pointerdown", (event) => {
    root.style.setProperty("--pt-x", `${event.clientX}px`);
    root.style.setProperty("--pt-y", `${event.clientY}px`);
  }, { capture: true });

  // A pinned visit target: at turbo:before-render the address bar has already moved.
  doc.addEventListener("turbo:visit", (event) => {
    target = new URL(event.detail.url).pathname;
  });

  doc.addEventListener("turbo:before-render", (event) => {
    const from = root.dataset.pageTransitionPath;
    const { newBody, resume } = event.detail;
    const plan = target && from && !sharesNamedElement(doc, newBody) ? planVisit(config(doc), from, target) : null;
    if (plan) {
      event.preventDefault();
      withCap(readyImages(doc, newBody, plan.style), READY_CAP_MS).then(() => resume());
      root.dataset.pageTransition = plan.style;
      if (plan.duration) root.style.setProperty("--pt-duration", `${plan.duration}ms`);
      root.dataset.pageTransitionAxis = plan.axis;
      root.style.setProperty("--pt-slant", `${plan.slant}%`);
      if (plan.color) root.style.setProperty("--pt-color", plan.color);
      else root.style.removeProperty("--pt-color");
      doc.dispatchEvent(new CustomEvent("page-transition:play", { detail: { ...plan, from, to: target } }));
    } else {
      delete root.dataset.pageTransition;
      delete root.dataset.pageTransitionAxis;
    }
  });

  doc.addEventListener("turbo:load", () => {
    root.dataset.pageTransitionPath = doc.defaultView.location.pathname;
    target = null;
  });
}

if (typeof document !== "undefined") install(document);
