// [unit] logo_download: the brand page's Download card (task logo-download-card). The custom PNG size keeps the
// drawing's aspect and rounds the other side as Logos::PngSizes does (halves up, never below 1); an icon preset fits
// the icon inside its square; the PNG is named after the SVG; the SVG is sized before it is drawn; and the rasteriser
// fetches, sizes, draws and encodes in that order.
import { test } from "node:test";
import assert from "node:assert/strict";

import {
  MAX_SIDE, announce, pngSize, customSize, outlineRect, drawRect, pngFilename, sizedSvg, rasterise,
  naturalSize, rasterSize, rasterFilename, rasterPlan, tableFormat, downloadTableLink, sizeWords, tableLinkLabel,
} from "../../app/javascript/logo_download.js";

const NAVBAR = [2560.42, 300.0];

test("a custom width keeps the aspect, the height rounded as the server rounds it", () => {
  assert.deepEqual(pngSize("width", 1000, ...NAVBAR), { width: 1000, height: 117 });
  assert.deepEqual(pngSize("width", "800", ...NAVBAR), { width: 800, height: 94 }, "the w800 preset's size");
  assert.deepEqual(pngSize("height", 500, ...NAVBAR), { width: 4267, height: 500 });
  assert.deepEqual(pngSize("width", 3, 2, 1), { width: 3, height: 2 }, "1.5 rounds up");
  assert.deepEqual(pngSize("width", 1, ...NAVBAR), { width: 1, height: 1 }, "never below one pixel");
});

test("a custom side out of range, not whole, or pushing the other past the limit is refused", () => {
  for (const bad of [0, -1, 12.5, "", "abc", MAX_SIDE + 1]) assert.equal(pngSize("width", bad, ...NAVBAR), null, String(bad));
  assert.equal(pngSize("height", 1200, ...NAVBAR), null, "10242 wide is past 8192");
});

test("an icon preset fits the icon inside its square, centred; a wide preset fills its canvas", () => {
  const rect = drawRect("contain", 512, 512, 662.45, 538.14);
  assert.equal(rect.width, 512);
  assert.ok(Math.abs(rect.height - (512 * 538.14) / 662.45) < 1e-9);
  assert.equal(rect.x, 0);
  assert.ok(Math.abs(rect.y - (512 - rect.height) / 2) < 1e-9);
  assert.deepEqual(drawRect("fill", 800, 94, ...NAVBAR), { x: 0, y: 0, width: 800, height: 94 });
});

// Task brand-page-split-layout: a custom Width × Height, with Keep aspect ratio on or off.
test("with the aspect kept, the side last typed sets the other", () => {
  assert.deepEqual(customSize({ width: "1000", height: "9", keep: true }, ...NAVBAR), { width: 1000, height: 117, fit: "fill" });
  assert.deepEqual(customSize({ width: "9", height: "500", keep: true, axis: "height" }, ...NAVBAR), { width: 4267, height: 500, fit: "fill" });
});

test("with the aspect not kept, both sides are as typed and the drawing fits inside; a bad side is refused", () => {
  assert.deepEqual(customSize({ width: "1200", height: "630", keep: false }, ...NAVBAR), { width: 1200, height: 630, fit: "contain" });
  assert.deepEqual(customSize({ width: "256", height: "256", keep: false }, 662.45, 538.14), { width: 256, height: 256, fit: "contain" },
    "N × N pads an icon to a square; there is no 1:1 toggle");
  for (const bad of ["", "0", "12.5", String(MAX_SIDE + 1)]) {
    assert.equal(customSize({ width: "1200", height: bad, keep: false }, ...NAVBAR), null, bad);
    assert.equal(customSize({ width: bad, height: "630", keep: false }, ...NAVBAR), null, bad);
  }
});

test("the canvas outline scales out from the logo as the page shows it", () => {
  // A 2:1 drawing shown 200 × 100 at (50, 40), on a 1000 × 1000 canvas: drawn 1000 × 500 at y 250, so k = 0.2.
  const rect = outlineRect({ left: 50, top: 40, width: 200, height: 100 }, { width: 1000, height: 1000, fit: "contain" }, 2, 1);
  assert.deepEqual(rect, { left: 50, top: -10, width: 200, height: 200 });
  // A canvas wider than the drawing puts the room at the sides.
  const wide = outlineRect({ left: 0, top: 0, width: 100, height: 100 }, { width: 300, height: 100, fit: "contain" }, 1, 1);
  assert.deepEqual(wide, { left: -100, top: 0, width: 300, height: 100 });
});

test("the PNG is named after the SVG with its size", () => {
  assert.equal(pngFilename("studio-icon-light.svg", 512, 512), "studio-icon-light-512x512.png");
  assert.equal(pngFilename("turf-navbar-rule4-second-dark-custom.svg", 800, 94), "turf-navbar-rule4-second-dark-custom-800x94.png");
});

test("the SVG's root is sized to the drawing, and only its root", () => {
  const svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 5" width="10" height="5"><svg width="1" height="1"/></svg>';
  assert.equal(sizedSvg(svg, 800, 400), '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 5" width="800" height="400"><svg width="1" height="1"/></svg>');
  assert.equal(sizedSvg('<svg viewBox="0 0 10 5"><g/></svg>', 20, 10), '<svg height="10" width="20" viewBox="0 0 10 5"><g/></svg>');
});

function fakeDeps(svgText, { ok = true, type = "image/svg+xml" } = {}) {
  const log = [];
  const blobs = [];
  const context = {
    set fillStyle(value) { log.push(["fillStyle", value]); },
    fillRect: (...args) => log.push(["fillRect", ...args]),
    drawImage: (image, ...args) => log.push(["drawImage", image.src, ...args]),
  };
  return {
    log,
    blobs,
    fetchFn: async (url) => { log.push(["fetch", url]); return { ok, status: ok ? 200 : 404, headers: { get: () => type }, text: async () => svgText }; },
    URL: { createObjectURL: (blob) => { blobs.push(blob); log.push(["createObjectURL"]); return "blob:svg"; }, revokeObjectURL: (url) => log.push(["revoke", url]) },
    createImage: () => ({ src: null, decode: async () => log.push(["decode"]) }),
    createCanvas: (width, height) => { log.push(["canvas", width, height]); return { getContext: () => context, toBlob: (cb, type) => { log.push(["toBlob", type]); cb({ type }); } }; },
  };
}

test("rasterise draws the sized SVG onto a canvas of exactly the asked pixels, on its background", async () => {
  const deps = fakeDeps('<svg viewBox="0 0 2 1" width="2" height="1"></svg>');
  const blob = await rasterise("/branding_kits/studio/navbar?tone=light", { size: { width: 800, height: 400, fit: "fill" }, naturalWidth: 2, naturalHeight: 1, background: "#FFFFFF" }, deps);
  assert.deepEqual(blob, { type: "image/png" });
  assert.deepEqual(deps.log, [
    ["fetch", "/branding_kits/studio/navbar?tone=light"], ["createObjectURL"], ["decode"], ["canvas", 800, 400],
    ["fillStyle", "#FFFFFF"], ["fillRect", 0, 0, 800, 400], ["drawImage", "blob:svg", 0, 0, 800, 400], ["toBlob", "image/png"], ["revoke", "blob:svg"],
  ]);
  assert.match(await deps.blobs[0].text(), /width="800" height="400"/);
});

test("rasterise leaves a transparent PNG unpainted, and refuses an answer that is not an SVG", async () => {
  const deps = fakeDeps('<svg viewBox="0 0 1 1"></svg>');
  await rasterise("/x", { size: { width: 16, height: 16, fit: "contain" }, naturalWidth: 1, naturalHeight: 1, background: null }, deps);
  assert.ok(!deps.log.some(([step]) => step === "fillRect"));
  await assert.rejects(rasterise("/x", { size: { width: 16, height: 16, fit: "fill" }, naturalWidth: 1, naturalHeight: 1 }, fakeDeps("<html>", { type: "text/html" })), /no SVG/);
});


// [unit] The /branding_kits table's one-click downloads (task logos-index-download-formats): the format comes from the table,
// the size is the type's default preset read against the SVG's own viewBox, a JPEG is filled with the tone's
// background and a PNG left transparent, and the SVG format leaves the link to download the file itself.

test("the drawing's size is read from the root viewBox", () => {
  assert.deepEqual(naturalSize('<?xml version="1.0"?><svg xmlns="x" viewBox="0 0 2560.42 300"><svg viewBox="0 0 1 1"/></svg>'), { width: 2560.42, height: 300 });
  assert.equal(naturalSize("<svg width=\"10\"></svg>"), null);
  assert.equal(naturalSize('<svg viewBox="0 0 0 5"></svg>'), null);
});

test("a default preset spec sizes the canvas as Logos::PngSizes does", () => {
  assert.deepEqual(rasterSize("width:800", ...NAVBAR), { width: 800, height: 94, fit: "fill" }, "the w800 preset");
  assert.deepEqual(rasterSize("long:512", 662.45, 538.14), { width: 512, height: 416, fit: "fill" }, "an icon's true aspect, long side 512");
  assert.deepEqual(rasterSize("long:512", 300, 600), { width: 256, height: 512, fit: "fill" }, "a tall icon's long side is its height");
  assert.deepEqual(rasterSize("long:512", 215, 217), { width: 512, height: 512, fit: "contain" }, "within 1% of square: N x N");
  assert.equal(rasterSize("bogus:1", 1, 1), null);
});

test("a raster file is named after the SVG with its size and extension", () => {
  assert.equal(rasterFilename("welding_v2-stacked-tagline-first-dark-custom.svg", 800, 640, "jpg"), "welding_v2-stacked-tagline-first-dark-custom-800x640.jpg");
});

const LINK = { svg: "/branding_kits/studio/navbar?tone=dark", filename: "studio-navbar-rule4-second-dark.svg", background: "#000000", rasterSize: "width:800", label: "Studio" };

test("a JPEG is filled with the tone's background; a PNG stays transparent", () => {
  const svg = '<svg viewBox="0 0 2 1"></svg>';
  const jpeg = rasterPlan(LINK, "jpeg", svg);
  assert.equal(jpeg.mime, "image/jpeg");
  assert.equal(jpeg.background, "#000000");
  assert.equal(jpeg.filename, "studio-navbar-rule4-second-dark-800x400.jpg");
  const png = rasterPlan(LINK, "png", svg);
  assert.equal(png.mime, "image/png");
  assert.equal(png.background, null);
  assert.equal(png.filename, "studio-navbar-rule4-second-dark-800x400.png");
  assert.equal(rasterPlan(LINK, "svg", svg), null);
  assert.throws(() => rasterPlan(LINK, "png", "<svg></svg>"), /no viewBox/);
});

function fakeLink(format, data = LINK) {
  const table = format ? { dataset: { downloadFormat: format } } : null;
  return { dataset: { ...data }, closest: (selector) => (selector === "[data-download-format]" ? table : null) };
}

test("a table link reads its format from its table, SVG when none is set", () => {
  assert.equal(tableFormat(fakeLink("jpeg")), "jpeg");
  assert.equal(tableFormat(fakeLink(null)), "svg");
});

test("a JPEG table download fetches the SVG once, fills the canvas, draws it and saves a .jpg", async () => {
  const deps = fakeDeps('<svg viewBox="0 0 2 1" width="2" height="1"></svg>');
  const saved = [];
  const plan = await downloadTableLink(fakeLink("jpeg"), deps, (blob, name) => saved.push([blob, name]));
  assert.deepEqual(plan.size, { width: 800, height: 400, fit: "fill" });
  assert.deepEqual(deps.log, [
    ["fetch", LINK.svg], ["createObjectURL"], ["decode"], ["canvas", 800, 400],
    ["fillStyle", "#000000"], ["fillRect", 0, 0, 800, 400], ["drawImage", "blob:svg", 0, 0, 800, 400], ["toBlob", "image/jpeg"], ["revoke", "blob:svg"],
  ]);
  assert.deepEqual(saved, [[{ type: "image/jpeg" }, "studio-navbar-rule4-second-dark-800x400.jpg"]]);
});

test("in the SVG format the table link is left to download the SVG itself", async () => {
  const deps = fakeDeps("<svg viewBox=\"0 0 1 1\"></svg>");
  assert.equal(await downloadTableLink(fakeLink("svg"), deps, () => assert.fail("nothing saved")), null);
  assert.deepEqual(deps.log, []);
});

test("a link's accessible name says the size it is drawn at", () => {
  assert.equal(sizeWords("width:800"), "800 px wide");
  assert.equal(sizeWords("long:512"), "512 px on its long side");
});

// Task brand-kit-applied-status (Shannon's light review of logos-index-download-formats): the table's format names the
// link on top of the server's label, so a saved choice's ", kit choice" cue is never dropped.
test("a table link's name keeps the server's label, kit choice included, in each format", () => {
  const served = "Download: Studio navbar logo, rule of 4, light, kit choice";
  assert.equal(tableLinkLabel(served, "svg", "width:800"), "Download SVG: Studio navbar logo, rule of 4, light, kit choice");
  assert.equal(tableLinkLabel(served, "png", "width:800"), "Download PNG, 800 px wide: Studio navbar logo, rule of 4, light, kit choice");
  assert.equal(tableLinkLabel(served, "jpeg", "long:512"), "Download JPEG, 512 px on its long side: Studio navbar logo, rule of 4, light, kit choice");
  assert.equal(tableLinkLabel("", "svg", "width:800", "Studio icon"), "Download SVG: Studio icon", "no served label: the logo's own");
});

test("a live status line is written, and shown or hidden, only when its text changes", () => {
  const writes = [];
  const line = { _text: "", _hidden: true };
  Object.defineProperty(line, "textContent", { get() { return this._text; }, set(v) { writes.push(["text", v]); this._text = v; } });
  Object.defineProperty(line, "hidden", { get() { return this._hidden; }, set(v) { writes.push(["hidden", v]); this._hidden = v; } });

  announce(line, "", { hideWhenEmpty: true });
  assert.deepEqual(writes, [], "already empty and hidden: nothing written");
  announce(line, "Too big", { hideWhenEmpty: true });
  assert.deepEqual(writes, [["text", "Too big"], ["hidden", false]]);
  announce(line, "Too big", { hideWhenEmpty: true });
  assert.equal(writes.length, 2, "the same text again is not re-announced");
  announce(line, "", { hideWhenEmpty: true });
  assert.deepEqual(writes.slice(2), [["text", ""], ["hidden", true]]);

  const summary = { _text: "a.png", _hidden: false };
  Object.defineProperty(summary, "textContent", { get() { return this._text; }, set(v) { writes.push(["summary", v]); this._text = v; } });
  announce(summary, "a.png");
  announce(summary, "");
  assert.deepEqual(writes.slice(4), [["summary", ""]], "without hideWhenEmpty the line is never hidden");
  assert.equal(summary._hidden, false);
});
