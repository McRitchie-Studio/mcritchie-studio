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
