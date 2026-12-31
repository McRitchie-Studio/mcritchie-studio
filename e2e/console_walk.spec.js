// The console is a tested surface (task console-and-budget-gate). Signed in as
// the seeded admin, this walks the pages the navbar and admin menu link and fails
// on any console error or uncaught page error. The pattern each app copies:
// PAGES; a walk that loads the first page, reaches the rest through Turbo (one
// document lives through it all) and goes Back; and a control that seeds one
// console error and one uncaught error and must report both. Third parties are
// refused and never counted (pinned by e2e/page_error_collector.spec.js).
const { test, expect } = require("@playwright/test");
const { watchPageErrors, blockThirdPartyRequests } = require("./helpers");

// What the signed-in navbar and admin menu link to, in menu order.
const PAGES = [
  "/",
  "/profile",
  "/admin/dashboard",
  "/devops",
  "/admin/style",
  "/branding_kits",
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

// A Turbo visit, as a link click makes one: "turbo" when Turbo rendered the new
// page in this document, "reload" when it loaded a new document instead (a page
// that opts out, or a tracked asset that changed). `loads()` counts document
// loads; a reload is over when the count has moved, not before.
async function turboVisit(page, path, loads) {
  const before = loads();
  const how = await page
    .evaluate(
      (to) =>
        new Promise((resolve) => {
          document.addEventListener("turbo:load", () => resolve("turbo"), { once: true });
          document.addEventListener("turbo:reload", () => resolve("reload"), { once: true });
          window.Turbo.visit(to);
        }),
      path
    )
    .catch((error) => {
      if (!/context was destroyed|navigation/i.test(String(error))) throw error;
      return "reload";
    });
  if (how === "reload") await expect.poll(loads, { message: `the document load of ${path}` }).toBeGreaterThan(before);
  return how;
}

async function walk(page, paths, { onPage = async () => {} } = {}) {
  const watch = watchPageErrors(page);
  const inFlight = watchOwnRequests(page);
  const visited = [];
  const reloads = [];
  let documentLoads = 0;
  page.on("load", () => { documentLoads += 1; });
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
    if ((await turboVisit(page, path, () => documentLoads)) === "reload") reloads.push(path);
    await arrive();
  }

  if (paths.length > 1) {
    await page.goBack();
    await settle(page, inFlight);
    expect(new URL(page.url()).pathname, "Back returns to the page before the last").toBe(paths[paths.length - 2]);
  }
  return { ...watch, visited, reloads };
}

test("the console stays clean across the signed-in pages", async ({ page }) => {
  test.setTimeout(90_000);
  const { pageErrors, visited, reloads, report } = await walk(page, PAGES);

  // Every page answered as itself: a redirect to /signin would walk nothing.
  expect(visited).toEqual(PAGES);
  // A page that reloads the document starts a new console: the walk would no
  // longer prove that one document survives every page.
  expect(reloads, "pages a Turbo visit reloaded in full").toEqual([]);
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

test("the walk reports a page it reached by a full reload", async ({ page }) => {
  const { reloads, visited } = await walk(page, ["/", "/profile", "/packages"], {
    onPage: async (current) => {
      // A tracked head tag the next page does not carry: Turbo answers that
      // with a document load, as it does after a deploy changes an asset.
      if (new URL(current.url()).pathname !== "/profile") return;
      await current.evaluate(() => {
        const tag = document.createElement("meta");
        tag.setAttribute("data-turbo-track", "reload");
        tag.name = "e2e-forces-a-reload";
        document.head.appendChild(tag);
      });
    },
  });

  expect(visited).toEqual(["/", "/profile", "/packages"]);
  expect(reloads).toEqual(["/packages"]);
});
