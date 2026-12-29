// [unit] page_transitions: one direction per app. A page change draws a fade or an
// unfold that moves the app's way, whatever the route and whichever way the visitor
// is going. A same-page visit plays nothing.
import { test } from "node:test";
import assert from "node:assert/strict";

import { DIRECTIONS, STYLES, hash, pickAxis, pickSlant, pickRandom, pickStyle, planVisit, withCap } from "../../app/javascript/page_transitions.js";

const PINNED = 0xee62fc4b;
const ROUTES = ["/", "/chat", "/contact", "/websites", "/marketing-kit", "/about", "/privacy", "/build"];
const FAMILY = ["unfold-left", "unfold-right", "unfold-top", "unfold-bottom"];
const SEEDS = ["mcritchie-studio", "turf-monster", "cyvasse", "commercial-welding", "voicebox", "alex-build", "moms-app", "rantly"];

test("every page change in an app plays the same style, in both directions", () => {
  const settings = { seed: "turf-monster", styles: FAMILY };
  const played = new Set();
  for (const from of ROUTES) for (const to of ROUTES) if (from !== to) played.add(planVisit(settings, from, to).style);
  assert.equal(played.size, 1);
});

test("a plan carries no direction", () => {
  assert.equal("direction" in planVisit({ seed: "s", styles: FAMILY }, "/", "/chat"), false);
});

test("seeds give apps different styles", () => {
  assert.ok(new Set(SEEDS.map((seed) => pickStyle({ seed, styles: FAMILY }))).size >= 2);
});

test("a pick stays inside the family, and an empty family picks nothing", () => {
  for (const seed of SEEDS) assert.ok(FAMILY.includes(pickStyle({ seed, styles: FAMILY })));
  assert.equal(pickStyle({ seed: "s", styles: [] }), null);
});

test("the hash is a pinned value, so an app keeps its transition across releases", () => {
  assert.equal(hash("a"), PINNED);
});

test("a plan names style and speed; a same-page visit or no config plays nothing", () => {
  const settings = { seed: "s", styles: ["cube"], duration: "300" };
  assert.deepEqual(planVisit(settings, "/", "/chat"), {
    style: "cube", duration: "300", slant: pickSlant({ seed: "s" }), axis: pickAxis({ seed: "s" }), color: undefined,
  });
  assert.equal(planVisit(settings, "/chat", "/chat"), null);
  assert.equal(planVisit(null, "/", "/chat"), null);
  assert.equal(planVisit({ seed: "s", styles: [] }, "/", "/chat"), null);
});

test("a chosen style overrides the seed", () => {
  assert.equal(planVisit({ seed: "s", styles: ["cube"], style: "fall" }, "/", "/chat").style, "fall");
});

test("the picked sets are all styles", () => {
  for (const style of [...FAMILY, "room-left", "room-right", "room-top", "room-bottom", "fade-left", "fade-right", "fade-top", "fade-bottom"]) {
    assert.ok(STYLES.includes(style));
  }
});

test("a slow image cannot hold the swap past the cap, and a fast one ends the wait", async () => {
  const never = new Promise(() => {});
  let fired = false;
  await withCap(never, 500, (done) => { fired = true; done(); });
  assert.equal(fired, true);
  assert.equal(await withCap(Promise.resolve("ready"), 500, () => {}), "ready");
});

test("in random mode each page change draws from the family, and all four can come up", () => {
  const settings = { seed: "s", styles: FAMILY, random: true };
  const draws = [0, 0.25, 0.5, 0.75, 0.999].map((value) => planVisit(settings, "/", "/chat", () => value).style);
  assert.deepEqual(draws, ["unfold-left", "unfold-right", "unfold-top", "unfold-bottom", "unfold-bottom"]);
  assert.equal(pickRandom([], () => 0), null);
});

test("a chosen style beats random, and a same-page visit draws nothing", () => {
  assert.equal(planVisit({ seed: "s", styles: FAMILY, random: true, style: "fall" }, "/", "/chat", () => 0).style, "fall");
  assert.equal(planVisit({ seed: "s", styles: FAMILY, random: true }, "/chat", "/chat"), null);
});

test("each direction holds one fade and one unfold, and no style serves two directions", () => {
  const all = Object.values(DIRECTIONS).flat();
  assert.equal(new Set(all).size, all.length);
  for (const [fade, unfold] of Object.values(DIRECTIONS)) {
    assert.match(fade, /^fade-/);
    assert.match(unfold, /^unfold-/);
    assert.ok(STYLES.includes(fade) && STYLES.includes(unfold));
  }
});

test("an app only ever plays its own direction, on every route, both ways", () => {
  const settings = { seed: "s", styles: DIRECTIONS.top, random: true };
  for (const from of ROUTES) for (const to of ROUTES) {
    if (from === to) continue;
    for (const value of [0, 0.5, 0.99]) assert.ok(DIRECTIONS.top.includes(planVisit(settings, from, to, () => value).style));
  }
});
