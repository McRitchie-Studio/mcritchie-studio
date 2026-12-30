const { test, expect } = require("@playwright/test");

// [e2e] THE SESSION ROSTER CHASES UNWRAPPED SESSIONS. /devops/sessions lists every
// agent session with how it ended. Picking "Not wrapped" keeps the seeded session
// that never ran /wrap (and still holds an open task, so it reads Chase) and drops
// the one /wrap sealed. Read-only against the e2e-roster-* fixtures in e2e/seed.rb.
test("the Not wrapped filter keeps only sessions that never wrapped", async ({ page }) => {
  const res = await page.goto("/devops/sessions");
  expect(res.ok()).toBe(true);

  const wrapped = page.locator("[data-test='session-roster-row'][data-session='e2e-roster-wrapped']");
  const chase = page.locator("[data-test='session-roster-row'][data-session='e2e-roster-chase']");
  await expect(wrapped).toBeVisible();
  await expect(wrapped.locator("[data-test='session-roster-ending']")).toContainText("Wrapped");
  await expect(chase.locator("[data-test='session-roster-ending']")).toContainText("Chase");
  await expect(chase.locator("[data-test='session-roster-open']")).toHaveText("1");

  await page.locator("[data-test='session-roster-filter'][data-ending='not_wrapped']").click();
  await expect(page).toHaveURL(/\/devops\/sessions\?ending=not_wrapped$/);
  await expect(chase).toBeVisible();
  await expect(wrapped).toHaveCount(0);
  await expect(page.locator("[data-test='session-roster-filter'][data-ending='not_wrapped']")).toHaveAttribute("aria-current", "page");
});

// [e2e] EACH ROW CARRIES ITS RESUME COMMAND. The wrapped fixture ran in ~/projects,
// so its row offers the exact `cd … && claude --resume <id>` to copy.
test("a session row offers its resume command to copy", async ({ page }) => {
  await page.goto("/devops/sessions");
  const copy = page.locator("[data-test='session-roster-row'][data-session='e2e-roster-wrapped'] [data-test='session-roster-resume-copy']");
  await expect(copy).toBeVisible();
  await expect(copy).toHaveText("cd /Users/alex/projects && claude --resume e2e-roster-wrapped");
  await expect(copy).toHaveAttribute("data-copy-clip", "cd /Users/alex/projects && claude --resume e2e-roster-wrapped");
  // The seed has no mailbox session, so the background toggle stays hidden.
  await expect(page.locator("[data-test='session-roster-background']")).toHaveCount(0);
  // The visible command is the button's name (label in name); the title describes it.
  await expect(copy).not.toHaveAttribute("aria-label", /.*/);
  await expect(copy).toHaveAttribute("title", "Copy resume command for session e2e-rost");
});

// [e2e] TOOLING SESSIONS SIT BESIDE AGENT SESSIONS. The same page lists what a
// soul's root key minted for one tool: its label, who ran it, the checks the
// tool's app made, and its state. Read-only against the e2e seed's two sessions.
test("tooling sessions show their label, caller, calls and state", async ({ page }) => {
  await page.goto("/devops/sessions");
  const section = page.locator("[data-test='tool-sessions']");
  await expect(section.getByRole("heading", { name: "Tooling sessions" })).toBeVisible();

  const live = section.locator("[data-test='tool-session-row'][data-state='live']");
  await expect(live).toHaveCount(1);
  await expect(live.locator("[data-test='tool-session-label']")).toHaveText("hank · email-to-prospect · cw:prospect_intake · 1 hour");
  await expect(live.locator("[data-test='tool-session-caller']")).toHaveText("e2e intake run");
  await expect(live.locator("[data-test='tool-session-calls']")).toHaveText("2");
  await expect(live.locator("[data-test='tool-session-last-used'] time")).toBeVisible();
  await expect(live.locator("[data-test='tool-session-state']")).toContainText("Live");

  const revoked = section.locator("[data-test='tool-session-row'][data-state='revoked']");
  await expect(revoked.locator("[data-test='tool-session-label']")).toContainText("lead-validation-sweep · cw:prospecting");
  await expect(revoked.locator("[data-test='tool-session-calls']")).toHaveText("0");
  await expect(revoked.locator("[data-test='tool-session-last-used']")).toContainText("Never");
  await expect(revoked.locator("[data-test='tool-session-state']")).toContainText("Revoked");

  // The agent sessions are still on the page above them.
  await expect(page.locator("[data-test='session-roster-row'][data-session='e2e-roster-wrapped']")).toBeVisible();
});
