const { test, expect } = require("@playwright/test");

// [e2e] /tasks/:slug Magic Link card (task qa-start-and-magic-link; Alex McRitchie
// 2026-11-27: "add a magic link to tasks so for an operator it's easy to just hop
// into a session"). The Local URL card keeps the raw URL for copying; its own Magic
// Link card points at the hub's local_review hop. The hop asks the LOCAL server to mint a
// single-use link and lands the operator signed in. The seeded task magic-link-demo
// (e2e/seed.rb) names a loopback port nothing serves, so the spec reads the hop's
// redirect and never follows it off-box.

const SLUG = "magic-link-demo";
const LOCAL = "http://localhost:4504/client-logos/kie.svg";

test("the Magic Link card, beside the Local URL card, hops to the local server's mint", async ({ page }) => {
  await page.goto(`/devops/tasks/${SLUG}`);

  await expect(page.getByRole("link", { name: LOCAL })).toBeVisible();
  const card = page.locator("[data-test='task-magic-link-card']");
  await expect(card).toBeVisible();
  await expect(card).toContainText("Magic Link");
  const magic = card.locator("[data-test='task-local-magic-link']");
  await expect(magic).toHaveText("Open the demo signed in");

  const href = await magic.getAttribute("href");
  expect(href).toMatch(new RegExp(`/tasks/${SLUG}/local_review$`));

  const response = await page.request.get(href, { maxRedirects: 0 });
  expect(response.status()).toBe(302);
  const target = new URL(response.headers()["location"]);
  expect(target.host).toBe("localhost:4504");
  expect(target.pathname).toBe("/_studio/local_review");
});

// The Mint button: the browser asks the LOCAL server for a fresh token
// (studio-engine GET /_studio/local_review.json) and the card prints the whole URL.
// Nothing serves :4504 here, so the route answers as that server would, CORS grant
// included; the spec exercises the card, the fetch, the CSP connect-src and the copy.
const MINTED = "http://localhost:4504/l/AbCdEfGh12345678";

test("Mint shows the whole minted URL, token and all, with Copy and its expiry", async ({ page, context }) => {
  await context.grantPermissions(["clipboard-read", "clipboard-write"]);
  await page.route("http://localhost:4504/_studio/local_review.json*", (route) =>
    route.fulfill({
      status: 200,
      contentType: "application/json",
      headers: { "Access-Control-Allow-Origin": new URL(page.url()).origin },
      body: JSON.stringify({ url: MINTED, expires_at: new Date(Date.now() + 15 * 60_000).toISOString() }),
    })
  );
  await page.goto(`/devops/tasks/${SLUG}`);
  const card = page.locator("[data-test='task-magic-link-card']");

  await card.locator("[data-test='task-magic-link-mint']").click();

  const url = card.locator("[data-test='task-magic-link-url']");
  await expect(url).toHaveText(MINTED);
  await expect(url).toHaveAttribute("href", MINTED);
  await expect(card).toContainText("Single use · expires");
  await expect(card.locator("[data-test='task-magic-link-mint']")).toHaveText("Mint another");

  await card.locator("[data-test='task-magic-link-copy']").click();
  await expect(card.locator("[data-test='task-magic-link-copy']")).toHaveText("Copied");
  expect(await page.evaluate(() => navigator.clipboard.readText())).toBe(MINTED);
});

test("a mint the local server cannot answer says so and keeps the hop link", async ({ page }) => {
  await page.route("http://localhost:4504/_studio/local_review.json*", (route) => route.abort("connectionrefused"));
  await page.goto(`/devops/tasks/${SLUG}`);
  const card = page.locator("[data-test='task-magic-link-card']");

  await card.locator("[data-test='task-magic-link-mint']").click();

  await expect(card.locator("[data-test='task-magic-link-error']")).toContainText("Could not mint");
  await expect(card.locator("[data-test='task-magic-link-minted']")).toBeHidden();
  await expect(card.locator("[data-test='task-local-magic-link']")).toBeVisible();
});
