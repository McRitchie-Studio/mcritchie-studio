// [e2e] The brand page's Download card (task logo-download-card; Alex McRitchie 2026-10-14 22:05: "allow for png downloading
// and some preset sizes. There are some integrations that have very specific size requirements and don't accept
// SVGs"). Each tab draws ONE logo with a Download card; a PNG at a preset size is a file of exactly that many pixels,
// read from the PNG's own header, on every type; a custom Width × Height keeps the aspect or, unticked, sets the canvas
// (shown dotted on the logo); and the card sits beside the logo, the controls beside the edit panel.
const fs = require("fs");
const { test, expect } = require("@playwright/test");
const { loginWithMagicLink } = require("./helpers");

// The PNG's own size: the IHDR chunk's width and height, and its colour type (6 is RGBA: it has an alpha channel).
function pngHeader(path) {
  const bytes = fs.readFileSync(path);
  expect(bytes.subarray(0, 8).toString("hex")).toBe("89504e470d0a1a0a");
  expect(bytes.subarray(12, 16).toString("ascii")).toBe("IHDR");
  return { width: bytes.readUInt32BE(16), height: bytes.readUInt32BE(20), colourType: bytes[25] };
}

const card = (page) => page.locator("[data-test='download-card']");

// Measure a logo's card only once the page has settled: every shown logo image decoded, and the text drawn in the
// web font. The card's height is the edit panel's, whose text is 2 px taller in Montserrat than in the fallback.
// THE CAUSE OF THE RED (CI runs 52920199472 and 42414130705, 2 px off): the engine declares Montserrat
// `font-display: optional`, so a page view whose font misses the first paint keeps the fallback until the next
// navigation. `document.fonts.ready` still resolves, because the font did load; it is only never drawn, and no
// wait on that page view closes the gap. So this turns the page's own @font-face rules to `swap`, which makes the
// drawn font a condition a wait can reach, then waits until the body text is measured in the web font.
async function settled(page) {
  await page.waitForFunction(() =>
    [...document.querySelectorAll("img[data-test='logo-image']")].every((img) => !img.offsetParent || (img.complete && img.naturalWidth > 0))
  );
  await page.evaluate(() => {
    for (const sheet of document.styleSheets) {
      let rules;
      try { rules = sheet.cssRules; } catch { continue; } // a cross-origin sheet has no readable rules
      for (const rule of rules) if (rule instanceof CSSFontFaceRule) rule.style.setProperty("font-display", "swap");
    }
  });
  await page.evaluate(() => document.fonts.ready.then(() => true));
  await expect.poll(() => drawnInWebFont(page), { message: "the page's text is drawn in its web font" }).toBe(true);
}

// True when the body's text is drawn in its first-named family, not in the families after it: one line of text is
// measured both ways, and the two widths differ only when the web font is the one drawn.
function drawnInWebFont(page) {
  return page.evaluate(() => {
    const families = getComputedStyle(document.body).fontFamily;
    const width = (family) => {
      const probe = document.createElement("span");
      probe.textContent = "Mmmmmmmmmm wwwww";
      probe.style.cssText = `position:absolute;visibility:hidden;white-space:nowrap;font-family:${family}`;
      document.body.appendChild(probe);
      const measured = probe.getBoundingClientRect().width;
      probe.remove();
      return measured;
    };
    return width(families) !== width(families.split(",").slice(1).join(","));
  });
}

// Picks PNG and a size on the card, clicks Download, and answers the file's header and its suggested name.
async function downloadPng(page, size) {
  await card(page).locator("label").filter({ has: page.locator("input[name='format'][value='png']") }).click();
  await pickSize(page, size);
  const [download] = await Promise.all([page.waitForEvent("download"), card(page).locator("[data-test='logo-download']").click()]);
  return { ...pngHeader(await download.path()), name: download.suggestedFilename() };
}

// Clicks a Size button (task brand-page-split-layout: three standard sizes and Custom, as radios in labels).
async function pickSize(page, key) {
  await card(page).locator("label").filter({ has: page.locator(`input[data-test='download-size-option'][value='${key}']`) }).click();
}

// The preset the card offers for the checked tone, as the server computed it.
async function preset(page, key) {
  return card(page).locator("input[data-test='download-tone-option']:checked").evaluate((input, k) => JSON.parse(input.dataset.presets).find((p) => p.key === k), key);
}

// Written as literal tests, not a loop: bin/e2e-executed-set-check counts `test(` calls in the source.
// Alex McRitchie, 2026-10-14 22:35: "the default should be to download the true aspect ratio but there should be a button to use
// 1:1 aspect ratio"; on 2026-10-27 the toggle gave way to Custom without Keep aspect ratio. Studio's chest is about
// 662 × 538, so its 512 preset is 512 × 416, or 512 × 512 padded.
test("the Studio icon at 512 downloads in its true aspect, 512 × 416, with transparency, named after the SVG", async ({ page }) => {
  await page.setViewportSize({ width: 1280, height: 900 });
  await loginWithMagicLink(page, "alex@test.com");
  await page.goto("/branding_kits/studio?type=icon");
  await expect(card(page)).toHaveCount(1);
  const png = await downloadPng(page, "512");
  expect([png.width, png.height]).toEqual([512, 416]);
  expect(png.colourType).toBe(6);
  expect(png.name).toMatch(/^studio-icon-(light|dark)-512x416\.png$/);
  await expect(card(page).locator("[data-test='download-summary']")).toContainText("true aspect");
});

test("the Studio icon as Custom 512 × 512 without Keep aspect ratio downloads 512 × 512, padded", async ({ page }) => {
  await page.setViewportSize({ width: 1280, height: 900 });
  await loginWithMagicLink(page, "alex@test.com");
  await page.goto("/branding_kits/studio?type=icon");
  await expect(card(page).locator("[data-test='download-square']")).toHaveCount(0); // no 1:1 toggle: Custom does it
  await pickSize(page, "custom");
  await card(page).locator("[data-test='download-keep-aspect']").uncheck();
  await card(page).locator("[data-test='download-custom-width']").fill("512");
  await card(page).locator("[data-test='download-custom-height']").fill("512");
  await expect(card(page).locator("[data-test='download-summary']")).toContainText("fitted, centred");
  await expect(page.locator("[data-test='download-canvas-outline']")).toBeVisible();
  const [download] = await Promise.all([page.waitForEvent("download"), card(page).locator("[data-test='logo-download']").click()]);
  const png = pngHeader(await download.path());
  expect([png.width, png.height]).toEqual([512, 512]);
  expect(download.suggestedFilename()).toMatch(/^studio-icon-(light|dark)-512x512\.png$/);
});

test("the Navbar tab's 800 wide preset downloads a PNG of exactly the preset's pixels", async ({ page }) => {
  await page.setViewportSize({ width: 1280, height: 900 });
  await loginWithMagicLink(page, "alex@test.com");
  await page.goto("/branding_kits/studio");
  await expect(page.locator("[data-test='logo-example']")).toHaveCount(1);
  const expected = await preset(page, "w800");
  expect(expected.width).toBe(800);
  const png = await downloadPng(page, "w800");
  expect([png.width, png.height]).toEqual([800, expected.height]);
  expect(png.name).toMatch(/^studio-navbar-rule4-second-(light|dark)-800x\d+\.png$/);
});

test("the Stacked tab's 400 wide preset downloads a transparent PNG of exactly the preset's pixels, its size in Width × Height", async ({ page }) => {
  await page.setViewportSize({ width: 1280, height: 900 });
  await loginWithMagicLink(page, "alex@test.com");
  await page.goto("/branding_kits/industries?type=stacked");
  await expect(page.locator("[data-test='logo-example']")).toHaveCount(1);
  await card(page).locator("label").filter({ has: page.locator("input[name='format'][value='png']") }).click();
  await expect(card(page).locator("[data-test='download-background']")).toHaveCount(0);
  const expected = await preset(page, "w400");
  const png = await downloadPng(page, "w400");
  expect([png.width, png.height]).toEqual([400, expected.height]);
  expect(png.colourType).toBe(6);
  await expect(card(page).locator("[data-test='download-custom-width']")).toHaveValue("400"); // the size, shown
  await expect(card(page).locator("[data-test='download-custom-height']")).toHaveValue(String(expected.height));
});

// Task brand-page-split-layout (Alex McRitchie 2026-10-27: "a px aspect ratio setter … a checkbox for keep aspect ratio
// … a dotted line should appear to show the visual aspect ratio"): Width × Height, kept or free.
test("with Keep aspect ratio a typed width sets the height, and the PNG is that size", async ({ page }) => {
  await page.setViewportSize({ width: 1280, height: 900 });
  await loginWithMagicLink(page, "alex@test.com");
  await page.goto("/branding_kits/studio");
  await expect(card(page).locator("input[data-test='download-format-option'][value='png']")).toBeChecked(); // PNG is the default
  await expect(card(page).locator("[data-test='download-custom']")).toBeVisible();
  await expect(card(page).locator("[data-test='download-keep-aspect']")).toBeChecked();
  await card(page).locator("[data-test='download-custom-width']").fill("1000");
  await expect(card(page).locator("input[data-test='download-size-option'][value='custom']")).toBeChecked(); // typing picks Custom
  const natural = await card(page).locator("input[data-test='download-tone-option']:checked")
    .evaluate((input) => [Number(input.dataset.naturalWidth), Number(input.dataset.naturalHeight)]);
  const height = Math.max(1, Math.floor((1000 * natural[1]) / natural[0] + 0.5));
  await expect(card(page).locator("[data-test='download-custom-height']")).toHaveValue(String(height));
  await expect(page.locator("[data-test='download-canvas-outline']")).toBeHidden(); // the canvas is the logo's own shape
  const [download] = await Promise.all([page.waitForEvent("download"), card(page).locator("[data-test='logo-download']").click()]);
  const png = pngHeader(await download.path());
  expect([png.width, png.height]).toEqual([1000, height]);
});

test("without Keep aspect ratio both sides are free, a dotted outline shows the canvas, and the PNG is exactly that size", async ({ page }) => {
  await page.setViewportSize({ width: 1280, height: 900 });
  await loginWithMagicLink(page, "alex@test.com");
  await page.goto("/branding_kits/studio?type=stacked");
  await expect(card(page).locator("[data-test='download-keep-aspect']")).toBeDisabled(); // a standard size keeps the shape
  await pickSize(page, "custom");
  await expect(card(page).locator("[data-test='download-keep-aspect']")).toBeEnabled();
  await card(page).locator("[data-test='download-keep-aspect']").uncheck();
  await card(page).locator("[data-test='download-custom-width']").fill("1200");
  await card(page).locator("[data-test='download-custom-height']").fill("630");
  const outline = page.locator("[data-test='download-canvas-outline']");
  await expect(outline).toBeVisible();
  const box = await outline.boundingBox();
  expect(Math.abs(box.width / box.height - 1200 / 630)).toBeLessThan(0.02); // the canvas's own shape
  const logo = await page.locator("[data-test='logo-frame'] img:visible").first().boundingBox();
  expect(box.x).toBeLessThanOrEqual(logo.x + 1); // around the logo
  expect(box.x + box.width).toBeGreaterThanOrEqual(logo.x + logo.width - 1);
  const [download] = await Promise.all([page.waitForEvent("download"), card(page).locator("[data-test='logo-download']").click()]);
  const png = pngHeader(await download.path());
  expect([png.width, png.height]).toEqual([1200, 630]);

  await card(page).locator("[data-test='download-keep-aspect']").check(); // kept again: the side last typed stays, the other follows
  await expect(outline).toBeHidden();
  await expect(card(page).locator("[data-test='download-custom-height']")).toHaveValue("630");
  await expect(card(page).locator("[data-test='download-custom-width']")).not.toHaveValue("1200");
});

// Task logos-docs-and-rollout-cleanup: the card re-syncs whenever a logo image resizes (its ResizeObserver: the image
// loading, the theme swapping light for dark), but the screen-reader summary is rewritten only when its text changes,
// so a theme swap does not re-announce it. Task logos-wrap-up-cleanup: the outline is knocked off the logo first, so
// its return proves the re-sync ran, and the summary is read only after it.
// An invalid custom side: the always-present status summary carries the error (a screen reader reads it), the visible
// error line shows it without a second status role, and a valid side brings both back (task logos-wrap-up-cleanup).
test("an invalid custom side is announced once in the summary, shown in the error line, and both recover", async ({ page }) => {
  await page.setViewportSize({ width: 1280, height: 900 });
  await loginWithMagicLink(page, "alex@test.com");
  await page.goto("/branding_kits/studio");
  const summary = card(page).locator("[data-test='download-summary']");
  const error = card(page).locator("[data-test='download-error']");
  await expect(summary).toHaveAttribute("role", "status");
  await expect(error).not.toHaveAttribute("role", "status");
  await card(page).locator("[data-test='download-custom-width']").fill("0");
  await expect(error).toBeVisible();
  await expect(error).toContainText("A custom side is a whole number of pixels");
  await expect(summary).toHaveText(await error.textContent());
  await card(page).locator("[data-test='download-custom-width']").fill("1000");
  await expect(error).toBeHidden();
  await expect(summary).toContainText("1000 ×");
});

test("a theme swap re-syncs the outline but leaves the unchanged summary alone", async ({ page }) => {
  await page.setViewportSize({ width: 1280, height: 900 });
  await loginWithMagicLink(page, "alex@test.com");
  await page.goto("/branding_kits/studio?type=stacked&context=light");
  await pickSize(page, "custom");
  await card(page).locator("[data-test='download-keep-aspect']").uncheck();
  await card(page).locator("[data-test='download-custom-width']").fill("1200");
  await card(page).locator("[data-test='download-custom-height']").fill("630");
  const outline = page.locator("[data-test='download-canvas-outline']");
  await expect(outline).toBeVisible();
  await card(page).locator("[data-download-summary]").evaluate((summary) => {
    window.summaryWrites = 0;
    new MutationObserver((records) => { window.summaryWrites += records.length; })
      .observe(summary, { childList: true, characterData: true, subtree: true });
  });
  await outline.evaluate((el) => { el.style.left = "-5000px"; }); // off the logo: only a re-sync puts it back
  await page.evaluate(() => document.documentElement.classList.add("dark")); // the dark image appears: the observer fires
  const logo = await page.locator("[data-test='logo-frame'] img:visible").first().boundingBox();
  await expect.poll(async () => (await outline.boundingBox()).x).toBeGreaterThan(logo.x - 400); // the re-sync ran
  const box = await outline.boundingBox();
  expect(box.x).toBeLessThanOrEqual(logo.x + 1); // around the logo now shown
  expect(box.x + box.width).toBeGreaterThanOrEqual(logo.x + logo.width - 1);
  expect(await page.evaluate(() => window.summaryWrites)).toBe(0);
  await card(page).locator("[data-test='download-custom-height']").fill("600"); // a real change is still written
  await expect.poll(() => page.evaluate(() => window.summaryWrites)).toBeGreaterThan(0);
});

// Task brand-page-split-layout: at desktop width the logo sits beside the edit panel, the two one height, then the
// Download card beside the controls; guides give the drawing the top row and put the edit panel in Download's place; a
// phone is one column.
test("every tab puts the logo beside Edit and Download beside the controls; one column on a phone", async ({ page }) => {
  await page.setViewportSize({ width: 1280, height: 900 });
  await loginWithMagicLink(page, "alex@test.com");

  for (const path of ["/branding_kits/studio", "/branding_kits/studio?type=stacked", "/branding_kits/studio?type=icon"]) {
    await page.goto(path);
    await expect(page.locator("[data-test='logo-type']")).toHaveAttribute("data-layout", "split");
    const logo = await page.locator("[data-test='logo-example']").boundingBox();
    const edit = await page.locator("[data-test='edit-panel']").boundingBox();
    const download = await card(page).boundingBox();
    const controls = await page.locator("[data-test='logo-control-card']").boundingBox();
    expect(edit.x).toBeGreaterThanOrEqual(logo.x + logo.width); // the edit panel beside the logo
    expect(Math.abs(edit.y - logo.y)).toBeLessThan(2);
    expect(Math.abs(logo.width - edit.width)).toBeLessThan(2); // halves
    expect(Math.abs(logo.height - edit.height)).toBeLessThan(2); // and of one height
    expect(download.y).toBeGreaterThanOrEqual(logo.y + logo.height);
    expect(Math.abs(download.x - logo.x)).toBeLessThan(2); // Download under the logo
    expect(controls.x).toBeGreaterThanOrEqual(download.x + download.width); // the controls beside it
    expect(Math.abs(controls.y - download.y)).toBeLessThan(2);
  }

  await page.goto("/branding_kits/studio?type=stacked");
  await settled(page);
  const normal = await page.locator("[data-test='logo-example']").boundingBox();
  await page.goto("/branding_kits/studio?type=stacked&guides=1");
  await expect(page.locator("[data-test='logo-type']")).toHaveAttribute("data-layout", "row");
  await settled(page);
  // the guide drawing takes the row
  const logo = await page.locator("[data-test='logo-example']").boundingBox();
  expect(logo.width).toBeGreaterThan(1000);
  await expect(page.locator("[data-test='edit-panel']")).toBeHidden(); // the edit panel put away
  await expect(card(page)).toBeVisible(); // Download stays
  expect(Math.abs(logo.height - normal.height)).toBeLessThan(2); // Show and Hide never move the page

  for (const brand of ["studio", "industries", "welding"]) { // the Navbar tab, whose plain logo is short
    await page.goto(`/branding_kits/${brand}`);
    await settled(page);
    const plain = await page.locator("[data-test='logo-example']").boundingBox();
    await page.goto(`/branding_kits/${brand}?guides=1`);
    await settled(page);
    const guides = await page.locator("[data-test='logo-example']").boundingBox();
    expect(Math.abs(guides.height - plain.height), brand).toBeLessThan(2);
  }

  await page.setViewportSize({ width: 375, height: 800 });
  await page.goto("/branding_kits/studio?type=stacked");
  const shown = await page.locator("[data-test='logo-example']").boundingBox();
  const below = await card(page).boundingBox();
  expect(below.y).toBeGreaterThanOrEqual(shown.y + shown.height);
  expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(375);
});

// The control for `settled` (task audit-follow-up-sweep). The web font is held back on the guides page view until
// that view has painted, so it first draws in the fallback font and, under `font-display: optional`, would keep it.
// Read after images and `document.fonts.ready` alone, the guides card is 2 px shorter than the plain one every time.
test("Show and Hide measure the same when the web font reaches one page view late", async ({ page }) => {
  await page.setViewportSize({ width: 1280, height: 900 });
  await loginWithMagicLink(page, "alex@test.com");
  let painted = Promise.resolve();
  await page.route(/\.woff2(\?|$)/, async (route) => {
    await painted;
    await route.continue();
  });

  await page.goto("/branding_kits/industries");
  await settled(page);
  const plain = await page.locator("[data-test='logo-example']").boundingBox();
  let release;
  painted = new Promise((resolve) => { release = resolve; });
  await page.goto("/branding_kits/industries?guides=1", { waitUntil: "commit" }); // `load` would wait for the held font
  await page.waitForFunction(() => performance.getEntriesByName("first-contentful-paint").length > 0);
  expect(await drawnInWebFont(page)).toBe(false); // the font missed the first paint: the reproduction is live
  release();
  await settled(page);
  const guides = await page.locator("[data-test='logo-example']").boundingBox();
  expect(Math.abs(guides.height - plain.height)).toBeLessThan(2);
});
