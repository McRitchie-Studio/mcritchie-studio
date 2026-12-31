// THE CONSOLE IS A TESTED SURFACE. Task console-and-budget-gate: Alex McRitchie's
// complaint was that the browser console "blows up" while he clicks around
// signed in, and no spec read it. This one signs in as the seeded admin, walks
// the pages the navbar and the admin menu link, and fails on any console error
// or uncaught page error. The nightly UI budget (bin/ui-budget) holds the same
// line on production's public pages, signed out.
//
// THE PATTERN OTHER APPS COPY (docs/agents/modules/testing.md, "E2E console
// walk"): one spec per app, three parts.
//   1. PAGES: the app's main signed-in pages, as a list a reviewer can read.
//   2. The walk: load the first page, reach every other one through Turbo, as a
//      click does, then go Back. One document lives through the whole walk, so a
//      listener bound twice or a module that breaks on its second visit shows up.
//   3. The control: the same walk with one seeded console error and one seeded
//      uncaught error must report both. A walk that cannot fail proves nothing.
//
// Third-party requests are refused (blockThirdPartyRequests) and third-party
// console lines are shown but not counted (watchPageErrors): the verdict must
// not depend on whether a CDN answered. Both are pinned by
// e2e/page_error_collector.spec.js.
const { test, expect } = require("@playwright/test");
const { watchPageErrors, blockThirdPartyRequests } = require("./helpers");

// What the signed-in navbar and admin menu link to, in menu order.
const PAGES = [
  "/",
  "/profile",
  "/admin/dashboard",
  "/devops",
  "/admin/style",
  "/logos",
  "/build/requests",
  "/books",
  "/agents/activities",
  "/admin/basement",
  "/build",
  "/chat",
  "/websites",
  "/packages",
  "/integrations",
  "/schedule",
  "/marketing-kit",
];

// The app's own requests still in flight. A Turbo visit is a same-document
// navigation, so Playwright's "networkidle" does not track it; this does. Only
// this origin counts: a third party must not decide when the walk moves on.
function watchOwnRequests(page) {
  const inFlight = new Set();
  const own = (request) => new URL(request.url()).origin === new URL(page.url()).origin;
  page.on("request", (request) => own(request) && inFlight.add(request));
  page.on("requestfinished", (request) => inFlight.delete(request));
  page.on("requestfailed", (request) => inFlight.delete(request));
  return inFlight;
}

// The page has rendered (two frames) and its own requests have all answered,
// so anything they would log has been logged.
async function settle(page, inFlight) {
  await page.evaluate(() => new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done))));
  await expect
    .poll(() => [...inFlight].map((request) => request.url()), { message: `requests still open on ${page.url()}` })
    .toEqual([]);
}

// A Turbo visit, as a link click makes one, resolved when the new page has
// rendered. A page that opts out of Turbo reloads the document instead; that
// tears this evaluate down, and the load is then the thing to wait for.
async function turboVisit(page, path) {
  const rendered = page.evaluate(
    (to) =>
      new Promise((resolve) => {
        document.addEventListener("turbo:load", () => resolve("turbo"), { once: true });
        window.Turbo.visit(to);
      }),
    path
  );
  const how = await rendered.catch((error) => {
    if (!/context was destroyed|navigation/i.test(String(error))) throw error;
    return "reload";
  });
  if (how === "reload") await page.waitForLoadState("load");
}

async function walk(page, paths, { onPage = async () => {} } = {}) {
  const watch = watchPageErrors(page);
  const inFlight = watchOwnRequests(page);
  const visited = [];
  await blockThirdPartyRequests(page);
  // An embedded third-party frame (the booking calendar) is refused too: its
  // document is a navigation, which blockThirdPartyRequests lets through.
  await page.route(/^https?:\/\//, (route) => {
    const request = route.request();
    const embedded = request.isNavigationRequest() && request.frame() !== page.mainFrame();
    const offsite = new URL(request.url()).origin !== new URL(page.url()).origin;
    return embedded && offsite ? route.abort("blockedbyclient") : route.fallback();
  });

  const arrive = async () => {
    await settle(page, inFlight);
    visited.push(new URL(page.url()).pathname);
    await onPage(page);
  };

  await page.goto(paths[0]);
  await arrive();
  for (const path of paths.slice(1)) {
    await turboVisit(page, path);
    await arrive();
  }

  if (paths.length > 1) {
    await page.goBack();
    await settle(page, inFlight);
    expect(new URL(page.url()).pathname, "Back returns to the page before the last").toBe(paths[paths.length - 2]);
  }
  return { ...watch, visited };
}

test("the console stays clean across the signed-in pages", async ({ page }) => {
  test.setTimeout(90_000);
  const { pageErrors, visited, report } = await walk(page, PAGES);

  // Every page answered as itself: a redirect to /signin would walk nothing.
  expect(visited).toEqual(PAGES);
  expect(pageErrors, report()).toHaveLength(0);
});

test("the walk reports a seeded console error and a seeded uncaught error", async ({ page }) => {
  const consoleMarker = "e2e-seeded-console-error";
  const throwMarker = "e2e-seeded-uncaught-error";

  const { pageErrors, report } = await walk(page, ["/", "/profile"], {
    onPage: async (current) => {
      if (new URL(current.url()).pathname !== "/profile") return;
      const thrown = current.waitForEvent("pageerror", (error) => error.message.includes(throwMarker));
      await current.evaluate(
        ([logged, raised]) => {
          console.error(logged);
          setTimeout(() => {
            throw new Error(raised);
          }, 0);
        },
        [consoleMarker, throwMarker]
      );
      await thrown;
    },
  });

  expect(pageErrors.join("\n"), report()).toContain(consoleMarker);
  expect(pageErrors.join("\n"), report()).toContain(throwMarker);
  expect(pageErrors).toHaveLength(2);
});
