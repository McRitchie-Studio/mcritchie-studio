const { test, expect } = require("@playwright/test");

// [e2e] The `accepted` CI-health strip on /deployments.
//
// WHAT IT ASSERTS, AND WHY NOT A COLOUR. The strip's state comes from ingested
// GithubWorkflowRun rows, which differ per environment — this lane runs against
// seeded fixtures, and the same spec shape is what prod-smoke would run. A spec
// that expected "turf-monster is green" would be asserting the fixture, and
// would red-seal a ship the moment the seed or the real branch disagreed.
//
// So it asserts the properties that hold in EVERY environment, which are also
// the ones that actually break: the strip is present, every chip carries a state
// rather than only a colour, and no chip renders in a state the model cannot
// produce. The colour-per-state mapping is covered where it is deterministic —
// test/views/accepted_health_strip_test.rb — and the ingested-row chain in
// test/integration/accepted_health_strip_test.rb.
test("the accepted-health strip renders with a legible state per repo", async ({ page }) => {
  const res = await page.goto("/deployments");
  expect(res.ok()).toBe(true);

  const strip = page.locator("[data-test='accepted-health']");
  await expect(strip).toBeVisible();

  // The headline is one of the three the model can produce — never blank, and
  // never a fourth value invented by a template edit.
  const summary = await strip.getAttribute("data-accepted-summary");
  expect(["green", "red", "unknown"]).toContain(summary);

  const chips = strip.locator("[data-accepted-repo]");
  const count = await chips.count();
  expect(count, "no repo chips rendered — the registry read is empty").toBeGreaterThan(0);

  for (let i = 0; i < count; i += 1) {
    const chip = chips.nth(i);
    const repo = await chip.getAttribute("data-accepted-repo");
    const state = await chip.getAttribute("data-accepted-state");

    expect(repo, "a chip rendered with no repo").toBeTruthy();
    expect(
      ["green", "red", "conflicted", "pending", "none", "unverified"],
      `${repo} rendered an unknown state: ${state}`
    ).toContain(state);

    // COLOUR IS NOT A STATUS. Whatever the dot is doing, the state must also be
    // readable — this is the assertion that fails if someone "simplifies" the
    // chip down to a coloured dot.
    await expect(chip.locator(".sr-only")).toHaveText(state);
  }
});

// IT SITS ABOVE THE RELEASE CARDS, which is the placement decision the task
// turned on: `accepted` health is a fact BEFORE any release candidate exists, so
// mixing it into the candidate grid would mix grains. Geometry is the only way
// to assert an ordering that a reader actually experiences.
test("the strip sits above the release dashboard, not inside it", async ({ page }) => {
  await page.goto("/deployments");

  const strip = await page.locator("[data-test='accepted-health']").boundingBox();
  const grid = await page.locator("[data-test='release-dashboard-grid']").boundingBox();

  expect(strip, "the strip is missing").not.toBeNull();
  expect(grid, "the release dashboard grid is missing").not.toBeNull();
  expect(
    strip.y + strip.height,
    "the strip is not above the release cards — pre-release state has been mixed into the candidate grid"
  ).toBeLessThanOrEqual(grid.y + 1);
});
